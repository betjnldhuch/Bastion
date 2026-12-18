#pragma once

namespace mapfiles {
// A game FILE* is opaque here. The ASI and the game use different CRTs.
using Open = void* (__cdecl*)(const char*, const char*);
void* OpenWithRetry(Open open, const char* path, const char* mode);
bool Install();
}
