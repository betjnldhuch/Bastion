#include "DirectWalk.h"
#include <raknet/RakClient.h>
#include <raknet/PacketEnumerations.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <memory>
#include <string_view>

namespace {
using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;
using RakNet::BitStream;
using RakNet::RPCParameters;
enum Rpc : uint8_t {
    Position = 12, Join = 25, Spawn = 52, Class = 128, RequestSpawn = 129, Init = 139
};
enum class Phase { Connecting, Joining, Selecting, Requesting, AwaitingPosition, Ready, Failed };
constexpr uint32_t protocol = 4057;
constexpr uint8_t onFoot = 207;

void writeText(BitStream& stream, std::string_view value) {
    stream.Write(static_cast<uint8_t>(value.size()));
    stream.Write(value.data(), static_cast<int>(value.size()));
}
} // namespace

struct BastionWalk {
    Phase phase = Phase::Connecting;
    Clock::time_point deadline = Clock::now() + 10s;
    Clock::time_point nextSend{};
    float x = 0, y = 0, z = 0;
    int16_t lastRight = 0, lastForward = 0;
    RakNet::RakClient client;

    BastionWalk() {
        client.RegisterAsRemoteProcedureCall(Init, receive<Init>, this);
        client.RegisterAsRemoteProcedureCall(Class, receive<Class>, this);
        client.RegisterAsRemoteProcedureCall(RequestSpawn, receive<RequestSpawn>, this);
        client.RegisterAsRemoteProcedureCall(Position, receive<Position>, this);
    }
    ~BastionWalk() { client.Disconnect(100); }

    void rpc(Rpc id, BitStream& payload, Phase next) {
        phase = client.RPC(id, &payload, RakNet::HIGH_PRIORITY, RakNet::RELIABLE_ORDERED,
                           0, false, RakNet::UNASSIGNED_NETWORK_ID, nullptr) ? next : Phase::Failed;
    }

    void join(RakNet::Packet& packet) {
        if (phase != Phase::Connecting || packet.length != 13) {
            phase = Phase::Failed;
            return;
        }
        BitStream accepted(packet.data, packet.length, false);
        accepted.IgnoreBits(9 * 8);
        uint32_t challenge;
        if (!accepted.Read(challenge)) { phase = Phase::Failed; return; }
        BitStream data;
        data.Write(protocol);
        data.Write(uint8_t{1});
        writeText(data, "Bastion_Lab");
        data.Write(challenge ^ protocol);
        writeText(data, "3E9"); // Fixed identity of the local fixture, never a device ID.
        writeText(data, "BastionLab");
        rpc(Join, data, Phase::Joining);
    }

    template<Rpc id>
    static void receive(RPCParameters* p, void* context) {
        auto& self = *static_cast<BastionWalk*>(context);
        if (!p || !p->input) { self.phase = Phase::Failed; return; }
        BitStream out;
        if constexpr (id == Init) {
            if (self.phase != Phase::Joining) return;
            out.Write(uint16_t{0});
            self.rpc(Class, out, Phase::Selecting);
        } else if constexpr (id == Class) {
            if (self.phase != Phase::Selecting) return;
            if (p->numberOfBitsOfData < 8 || !p->input[0]) { self.phase = Phase::Failed; return; }
            self.rpc(RequestSpawn, out, Phase::Requesting);
        } else if constexpr (id == RequestSpawn) {
            if (self.phase != Phase::Requesting) return;
            uint32_t permission;
            if (p->numberOfBitsOfData != 32 || !BitStream(p->input, 4, false).Read(permission)
                || (permission != 1 && permission != 2)) { self.phase = Phase::Failed; return; }
            self.rpc(Spawn, out, Phase::AwaitingPosition);
        } else if constexpr (id == Position) {
            if (self.phase != Phase::AwaitingPosition && self.phase != Phase::Ready) return;
            if (p->numberOfBitsOfData != 96) { self.phase = Phase::Failed; return; }
            BitStream data(p->input, 12, false);
            float x, y, z;
            if (!data.Read(x) || !data.Read(y) || !data.Read(z) ||
                !std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) {
                self.phase = Phase::Failed;
                return;
            }
            self.x = x; self.y = y; self.z = z;
            self.deadline = Clock::now() + 2s;
            self.phase = Phase::Ready;
        }
    }

    void poll() {
        for (int i = 0; i < 64 && phase != Phase::Failed; ++i) {
            auto* packet = client.Receive();
            if (!packet) break;
            if (packet->length) {
                switch (packet->data[0]) {
                    case RakNet::ID_CONNECTION_REQUEST_ACCEPTED: join(*packet); break;
                    case RakNet::ID_DISCONNECTION_NOTIFICATION:
                    case RakNet::ID_CONNECTION_LOST:
                    case RakNet::ID_CONNECTION_ATTEMPT_FAILED:
                    case RakNet::ID_NO_FREE_INCOMING_CONNECTIONS:
                    case RakNet::ID_CONNECTION_BANNED:
                    case RakNet::ID_INVALID_PASSWORD: phase = Phase::Failed; break;
                }
            }
            client.DeallocatePacket(packet);
        }
        if (Clock::now() >= deadline) phase = Phase::Failed;
    }

    void move(float right, float forward) {
        const auto now = Clock::now();
        const float length = std::hypot(right, forward);
        if (!std::isfinite(length) || length < .03f) right = forward = 0;
        const float scale = 128.f / std::max(1.f, std::hypot(right, forward));
        const auto lr = static_cast<int16_t>(std::lround(right * scale));
        const auto ud = static_cast<int16_t>(std::lround(-forward * scale));
        const bool stopped = lr == 0 && ud == 0;
        if (now < nextSend && !(stopped && (lastRight || lastForward))) return;

        // Fixture constants only. Position always echoes RPC 12; Pawn integrates axes.
        BitStream data;
        data.Write(onFoot);
        data.Write(lr); data.Write(ud); data.Write(uint16_t{0});
        data.Write(x); data.Write(y); data.Write(z);
        data.Write(1.f); data.Write(0.f); data.Write(0.f); data.Write(0.f);
        data.Write(uint8_t{100}); data.Write(uint8_t{0});
        data.Write(uint8_t{0}); data.Write(uint8_t{0});
        for (int i = 0; i < 6; ++i) data.Write(0.f);
        for (int i = 0; i < 3; ++i) data.Write(uint16_t{0});
        if (data.GetNumberOfBitsUsed() != 69 * 8 ||
            !client.Send(&data, RakNet::HIGH_PRIORITY, RakNet::UNRELIABLE_SEQUENCED, 0)) {
            phase = Phase::Failed;
            return;
        }
        lastRight = lr; lastForward = ud;
        nextSend = now + (stopped ? 100ms : 33ms);
    }
};

extern "C" BastionWalk* bastion_walk_open(uint16_t port) {
    if (!port) return nullptr;
    try {
        auto s = std::make_unique<BastionWalk>();
        if (!s->client.Connect("127.0.0.1", port, 0, 0, 2)) return nullptr;
        return s.release();
    } catch (...) { return nullptr; }
}

extern "C" int32_t bastion_walk_tick(BastionWalk* s, float right, float forward,
                                     float* x, float* y, float* z) {
    if (!s || !x || !y || !z) return WalkFailed;
    try {
        s->poll();
        if (s->phase == Phase::Ready) s->move(right, forward);
        if (s->phase == Phase::Failed) return WalkFailed;
        if (s->phase != Phase::Ready) return WalkJoining;
        *x = s->x; *y = s->y; *z = s->z;
        return WalkReady;
    } catch (...) { s->phase = Phase::Failed; return WalkFailed; }
}

extern "C" void bastion_walk_close(BastionWalk* s) { delete s; }
