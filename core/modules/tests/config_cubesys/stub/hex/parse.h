// Stand-in for hex/parse.h.
#pragma once
#include <arpa/inet.h>

inline bool HexParseIP(const char* value, int family, void* addr)
{
    return inet_pton(family, value, addr) == 1;
}
