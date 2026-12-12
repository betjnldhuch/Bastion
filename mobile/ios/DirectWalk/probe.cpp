#include "DirectWalk.h"
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <thread>

int main(int argc, char** argv) {
    using namespace std::chrono;
    using Clock = steady_clock;
    if (argc != 2) return 2;
    const int port = std::atoi(argv[1]);
    if (port <= 0 || port > 65535) return 2;
    std::unique_ptr<BastionWalk, decltype(&bastion_walk_close)> session(
        bastion_walk_open(static_cast<uint16_t>(port)), bastion_walk_close);
    if (!session) return 3;
    float x = 0, y = 0, z = 0;
    const auto deadline = Clock::now() + 15s;
    auto started = Clock::time_point{};
    float x0 = 0, y0 = 0, stoppedX = 0, stoppedY = 0;
    bool stopSeen = false;
    while (Clock::now() < deadline) {
        const auto t = started == Clock::time_point{} ? 0ms : duration_cast<milliseconds>(Clock::now()-started);
        const int status = bastion_walk_tick(session.get(), t >= 600ms && t < 1200ms ? 1.f : 0.f,
                                             t < 600ms ? 1.f : 0.f, &x, &y, &z);
        if (status == WalkFailed) { std::cerr << "connection or protocol failure\n"; return 4; }
        if (status == WalkReady) {
            if (started == Clock::time_point{}) {
                started = Clock::now();
                x0 = x; y0 = y;
                std::cout << "spawn " << x << " " << y << " " << z << std::endl;
            }
            if (t >= 1500ms && !stopSeen) {
                stoppedX = x; stoppedY = y; stopSeen = true;
                std::cout << "stop " << x << " " << y << std::endl;
            }
            if (t >= 1900ms) {
                return x-x0 > .5f && y-y0 > .5f && x-x0 < 2.5f && y-y0 < 2.5f &&
                    std::hypot(x-stoppedX,y-stoppedY) < .01f ? 0 : 5;
            }
        }
        std::this_thread::sleep_for(5ms);
    }
    return 6;
}
