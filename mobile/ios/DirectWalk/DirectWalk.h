#pragma once
#include <stdint.h>

#if defined(_WIN32) && defined(BastionDirect_EXPORTS)
#define BASTION_API __declspec(dllexport)
#elif defined(_WIN32)
#define BASTION_API __declspec(dllimport)
#else
#define BASTION_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// One owner thread. This lab only connects to the disposable loopback mode.
typedef struct BastionWalk BastionWalk;
enum { WalkFailed = -1, WalkJoining = 0, WalkReady = 1 };
BASTION_API BastionWalk* bastion_walk_open(uint16_t port);
BASTION_API int32_t bastion_walk_tick(BastionWalk* session, float right, float forward,
                                      float* x, float* y, float* z);
BASTION_API void bastion_walk_close(BastionWalk* session);

#ifdef __cplusplus
}
#endif
