// Stand-in for hex/string_util.h.
#pragma once
#include <sstream>
#include <string>
#include <vector>

namespace hex_string_util {
inline std::vector<std::string> split(const std::string& s, char delim)
{
    std::vector<std::string> out;
    std::stringstream ss(s);
    std::string item;
    while (std::getline(ss, item, delim))
        out.push_back(item);
    return out;
}
}
