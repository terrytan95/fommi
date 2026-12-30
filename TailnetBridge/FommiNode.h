#include "../PairCode/bridge/FommiCode.h"

// The caller frees the UTF-8 status response. No auth information is logged.
char *FommiNodeStatus(const char *directory, const char *hostname);
int FommiNodeRelay(const char *binding, const char *peer, const char *address, const void *ticket32);
int FommiNodeStop(int forget);
