// Keeps libmpv from freezing the app when no PipeWire server is running.
//
// libmpv looks for PipeWire devices whenever a player is created. With no
// server to answer, it stops its PipeWire loop right after starting it, and
// PipeWire (seen with 1.6.2) can miss that stop: pw_thread_loop_stop then
// waits forever, on libmpv's core thread. Playback never starts, and the next
// blocking libmpv call takes the whole window with it.
//
// This file defines pw_thread_loop_new, the first call of that lookup, in the
// executable, where the dynamic linker finds it before libpipewire's own. With
// no server it fails there, before there is a loop to stop, and libmpv moves
// on to its next output as it does for any missing one. With a server it is
// libpipewire's function, untouched. The check runs on every call, so a server
// started later is picked up by the next player.
//
// Whether a server is running is decided, and tested, in Rust
// (native/linthra_core/src/pipewire.rs). Only the symbol has to live here.

#include <dlfcn.h>

#include <cerrno>

struct pw_thread_loop;
struct spa_dict;

namespace {

// Finds `symbol` in `library`. The handle is kept open: what is found here
// runs for as long as the app does.
template <typename Function>
Function Find(const char* library, int flags, const char* symbol) {
  void* handle = dlopen(library, RTLD_LAZY | flags);
  return handle == nullptr
             ? nullptr
             : reinterpret_cast<Function>(dlsym(handle, symbol));
}

bool ServerIsRunning() {
  static const auto running = Find<bool (*)()>(
      "liblinthra_core.so", 0, "linthra_pipewire_server_running");
  // Without an answer the lookup goes ahead as if this file weren't here.
  return running == nullptr || running();
}

}  // namespace

extern "C" __attribute__((visibility("default"))) pw_thread_loop*
pw_thread_loop_new(const char* name, const spa_dict* props) {
  if (!ServerIsRunning()) {
    errno = EHOSTDOWN;
    return nullptr;
  }
  // libmpv brought the library in, so it is looked up here and never loaded.
  static const auto new_loop =
      Find<pw_thread_loop* (*)(const char*, const spa_dict*)>(
          "libpipewire-0.3.so.0", RTLD_NOLOAD, "pw_thread_loop_new");
  if (new_loop == nullptr) {
    errno = ENOSYS;
    return nullptr;
  }
  return new_loop(name, props);
}
