#include "transport.hpp"
#include <httplib.h>

Transport::Transport() = default;
Transport::~Transport() { stop(); }

bool Transport::start(const char* bind, int port, const char* cert, const char* key) {
    server_ = std::make_unique<httplib::SSLServer>(cert, key);
    if (!server_->is_valid()) return false;
    server_->new_task_queue = [] { return new httplib::ThreadPool(3, 6, 32); };
    server_->set_payload_max_length(4096);
    server_->set_read_timeout(5, 0);
    server_->set_write_timeout(5, 0);
    server_->set_keep_alive_max_count(15);
    auto endpoint = [this](const httplib::Request& req, httplib::Response& res) {
        auto respond = [&res](Reply reply) {
            res.status = reply.status;
            // Do not keep a rejected connection in the client's pool.
            if (reply.status == 401) res.set_header("Connection", "close");
            res.set_header("Cache-Control", "no-store");
            res.set_content(reply.body.dump(), "application/json; charset=utf-8");
        };
        Json data = Json::parse(req.body, nullptr, false);
        if (!data.is_object()) { respond(errorReply(400, "Некорректный запрос.")); return; }
        auto call = std::make_shared<Call>();
        call->operation = req.path.substr(req.path.rfind('/') + 1);
        call->address = req.remote_addr;
        call->port = req.remote_port;
        auto auth = req.get_header_value("Authorization");
        if (auth.size() == 71 && auth.compare(0, 7, "Bearer ") == 0) call->token = auth.substr(7);
        // Verify the exact bytes sent by the client, not re-encoded JSON.
        auto proof = req.get_header_value("X-Bastion-Proof");
        if (!proof.empty() && proof.size() <= 85 && req.get_header_value_count("X-Bastion-Proof") == 1) {
            call->proof = std::move(proof);
            call->rawBody = req.body;
        }
        call->data = std::move(data);
        call->deadline = Clock::now() + std::chrono::seconds(4);
        auto future = call->reply.get_future();
        {
            std::lock_guard<std::mutex> lock(mutex_);
            if (stopping_ || queue_.size() >= 32) { respond(errorReply(503,"Сервер занят.")); return; }
            queue_.push_back(call);
        }
        if (future.wait_until(call->deadline) != std::future_status::ready) {
            respond(errorReply(503,"Сервер временно недоступен.")); return;
        }
        respond(future.get());
    };
    for (auto name : {"join","state","dialog","chat","move","drive","key","leave"})
        server_->Post(std::string("/bastion/v1/") + name, endpoint);
    if (!server_->bind_to_port(bind, port)) return false;
    listener_ = std::thread([this] { server_->listen_after_bind(); });
    return true;
}

std::deque<std::shared_ptr<Call>> Transport::take() {
    std::lock_guard<std::mutex> lock(mutex_);
    std::deque<std::shared_ptr<Call>> batch;
    batch.swap(queue_);
    return batch;
}

void Transport::stop() {
    {
        std::lock_guard<std::mutex> lock(mutex_);
        stopping_ = true;
        for (auto& call : queue_) call->reply.set_value(errorReply(503,"Сервер закрывается."));
        queue_.clear();
    }
    if (server_) server_->stop();
    if (listener_.joinable()) listener_.join();
}
