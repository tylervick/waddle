// Command-line host for the engine as the app runs it: one process, one or
// more sessions, each a call to WoofIOS_Run, as EngineSession.swift makes
// when a player starts a game, quits to the launcher and starts another.
//
//   woof-host --session <dir> <engine arguments...>
//             [--session <dir> <engine arguments...>]...
//
// Each session runs with <dir> as its working directory, which is where
// -levelstat writes levelstat.txt. Exits 0 only if every session returned 0.
//
// Test tooling for Scripts/demo-differential.sh; no part of the app.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "woof_ios.h"

int main(int argc, char **argv)
{
    if (argc < 3 || strcmp(argv[1], "--session") != 0)
    {
        fprintf(stderr, "usage: %s --session <dir> <engine arguments...> "
                        "[--session <dir> <engine arguments...>]...\n",
                argv[0]);
        return 2;
    }

    int session = 0;
    int i = 1;
    while (i < argc)
    {
        // argv[i] is "--session"; argv[i + 1] its directory.
        if (i + 1 >= argc)
        {
            fprintf(stderr, "woof-host: --session needs a directory\n");
            return 2;
        }
        const char *dir = argv[i + 1];
        int first = i + 2;
        int end = first;
        while (end < argc && strcmp(argv[end], "--session") != 0)
        {
            end++;
        }

        // The engine keeps the vector it is given (myargv), so each session
        // gets its own, with the program name the engine expects in slot 0.
        int count = end - first + 1;
        char **session_argv = calloc((size_t)count + 1, sizeof(char *));
        if (!session_argv)
        {
            return 2;
        }
        session_argv[0] = argv[0];
        for (int j = first; j < end; j++)
        {
            session_argv[j - first + 1] = argv[j];
        }

        session++;
        if (chdir(dir) != 0)
        {
            perror(dir);
            return 2;
        }
        int rc = WoofIOS_Run(count, session_argv);
        fprintf(stderr, "woof-host: session %d returned %d\n", session, rc);
        if (rc != 0)
        {
            const char *message = WoofIOS_LastErrorMessage();
            if (message && *message)
            {
                fprintf(stderr, "woof-host: %s\n", message);
            }
            return 1;
        }
        i = end;
    }
    return 0;
}
