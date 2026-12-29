#include "my_application.h"

// Keeps what the app serves to its own player on this device. With http_proxy
// set, libmpv and Dart would ask the proxy for http://127.0.0.1 too, which it
// can't reach and has no business knowing about. Set before the first thread
// starts, since both read the environment later on.
static void keep_loopback_off_the_proxy() {
  const gchar* set = g_getenv("no_proxy");
  if (set == nullptr) {
    set = g_getenv("NO_PROXY");
  }
  g_autofree gchar* all = set == nullptr || *set == '\0'
                              ? g_strdup("127.0.0.1")
                              : g_strconcat(set, ",127.0.0.1", nullptr);
  g_setenv("no_proxy", all, TRUE);
  g_setenv("NO_PROXY", all, TRUE);
}

int main(int argc, char** argv) {
  keep_loopback_off_the_proxy();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
