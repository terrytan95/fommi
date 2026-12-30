#include <stdlib.h>

int fommiReadState(const char *key, void **out);
int fommiWriteState(const char *key, const void *data, size_t size);
int fommiDeleteState(const char *key);
