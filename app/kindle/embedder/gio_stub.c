// Stand-in for libgio-2.0.so.0 on the Kindle.
//
// path_provider_linux dlopen()s libgio by name and looks up
// g_application_get_default, which the firmware's old GLib lacks, so the
// lookup throws and app startup fails. The embedder loads this stub first;
// glibc then hands it out for that dlopen (matching SONAME). With no
// GApplication, path_provider falls back to the executable name for its
// directories, which is what we want anyway.
#include <stddef.h>

void* g_application_get_default(void) { return NULL; }
const char* g_application_get_application_id(void* app) {
  (void)app;
  return NULL;
}
