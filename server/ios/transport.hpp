#pragma once
#include <json.hpp>
#include <chrono>
#include <deque>
#include <future>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

namespace httplib { class SSLServer; }
using Json = nlohmann::json;
using Clock = std::chrono::steady_clock;

struct Reply {
    int status;
    Json body;
};
inline Reply errorReply(int status, const char* message) { return {status, {{"error", message}}}; }

struct Call {
    std::string operation, address, token;
    std::string proof, rawBody;
    int port = 0;
    Json data;
    Clock::time_point deadline;
    std::promise<Reply> reply;
};

// HTTP workers only enqueue, the open.mp tick owns every game object and session.
class Transport {
public:
    Transport();
    ~Transport();
    bool start(const char* bind, int port, const char* cert, const char* key);
    void stop();
    std::deque<std::shared_ptr<Call>> take();

private:
    std::unique_ptr<httplib::SSLServer> server_;
    std::thread listener_;
    std::mutex mutex_;
    bool stopping_ = false;
    std::deque<std::shared_ptr<Call>> queue_;
};
