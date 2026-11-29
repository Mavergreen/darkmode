/* For it_rebind_multi: an image loaded after the rebinding, calling both rebound symbols. */
#include <unistd.h>
int late_pid(void) { return (int)getpid(); }
int late_ppid(void) { return (int)getppid(); }
