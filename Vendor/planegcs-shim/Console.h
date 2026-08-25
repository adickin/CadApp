// Native stand-in for planegcs's Emscripten-only Console.h (see README.md in
// this directory). Only Console::Log(const char*), always called with an
// already-formatted string via .c_str(), is used by the sources we compile.
#ifndef PLANEGCS_SHIM_CONSOLE_H
#define PLANEGCS_SHIM_CONSOLE_H

#include <cstdio>
#include <cstdarg>

class Console {
public:
    static void Log(const char* format, ...) {
        va_list args;
        va_start(args, format);
        std::vfprintf(stderr, format, args);
        va_end(args);
    }
};

#endif // PLANEGCS_SHIM_CONSOLE_H
