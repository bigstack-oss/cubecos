// Stand-in for hex/cli_util.h: just what cli_cubesys.h and cli_cubeha.h call.
#pragma once
#include <cstdarg>
#include <cstdio>
#include <iostream>
#include <string>
#include <vector>
#include <unistd.h>

typedef std::vector<std::string> CliList;

inline void CliPrintf(const char* format, ...)
{
    va_list ap;
    va_start(ap, format);
    vprintf(format, ap);
    va_end(ap);
    printf("\n");
}

inline bool CliReadLine(const char* prompt, std::string& line)
{
    printf("%s\n", prompt);
    return (bool)std::getline(std::cin, line);
}

inline int CliReadListIndex(const CliList& list)
{
    std::string line;
    return CliReadLine("Enter index: ", line) ? std::stoi(line) - 1 : -1;
}

inline bool FirstTimeSetupRequired()
{
    return access(CUBE_STATE_DIR "/configured", F_OK) != 0;
}
