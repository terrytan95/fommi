#pragma once
#include <stdint.h>

// Each buffer belongs to the caller. Input is copied before the call returns.
#define FOMMI_PROOF_MAX 1024
uintptr_t FommiCodeBegin(const void *digits6, const void *host32, const void *controller32,
                         const void *first, int length, void *output, int *size);
int FommiCodeFinish(uintptr_t handle, const void *packet, int length, void *output);
void FommiCodeClose(uintptr_t handle);
