// Dispatches to the commands cli_advisor.cpp registers, so the logic test can
// drive them the same way an operator drives hex_cli, plus real
// implementations of the handful of hex_cli/hex_sdk helpers cli_advisor.cpp
// calls -- enough to run the code under test, not to re-implement the CLI.
#include <cerrno>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include <fcntl.h>
#include <sys/wait.h>
#include <unistd.h>

typedef std::vector<std::string> CliList;

// Records the timeout HexSystemF was asked for alongside the command, in a
// fixed file in the current directory -- the same technique config_advisor's
// stub driver uses, so a test can assert nothing here waits forever.
static void
LogSystem(int timeout, const char *cmd)
{
    int fd = open("hex_system.log", O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (fd < 0)
        return;
    FILE *fp = fdopen(fd, "a");
    if (!fp) {
        close(fd);
        return;
    }
    fprintf(fp, "%d %s\n", timeout, cmd);
    fclose(fp);
}

// Same shape as the real HexSystemF: runs the formatted command through the
// shell and returns its raw wait status. The timeout is recorded, not
// enforced -- nothing spawned by this test runs long enough for that to matter.
int
HexSystemF(int timeout, const char *fmt, ...)
{
    char cmd[4096];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(cmd, sizeof(cmd), fmt, ap);
    va_end(ap);
    LogSystem(timeout, cmd);
    return system(cmd);
}

// The array form, for a command whose argument count is not known when it is
// written. argv[0] is the program, as in the real HexSpawnV.
int
HexSpawnV(int /*timeout*/, char *const argv[])
{
    pid_t pid = fork();
    if (pid < 0)
        return -1;
    if (pid == 0) {
        execv(argv[0], argv);
        _exit(127);
    }
    int status = 0;
    while (waitpid(pid, &status, 0) == -1 && errno == EINTR)
        ;
    return status;
}

// Runs arg0 with the given argv (NULL-terminated, as HexSpawn's callers write
// it) and returns its raw wait status -- same shape as the real HexSpawn, so
// a "!= 0 means it failed" check behaves the same here as it would in
// production.
int
HexSpawn(int /*timeout*/, const char *arg0, ...)
{
    std::vector<char*> argv;
    argv.push_back(const_cast<char*>(arg0));

    va_list ap;
    va_start(ap, arg0);
    for (;;) {
        char *a = va_arg(ap, char*);
        argv.push_back(a);
        if (!a)
            break;
    }
    va_end(ap);

    pid_t pid = fork();
    if (pid < 0)
        return -1;
    if (pid == 0) {
        execv(arg0, argv.data());
        _exit(127);
    }
    int status = 0;
    while (waitpid(pid, &status, 0) == -1 && errno == EINTR)
        ;
    return status;
}

void
CliPrintf(const char *format, ...)
{
    va_list ap;
    va_start(ap, format);
    vprintf(format, ap);
    va_end(ap);
    printf("\n");
}

void
CliPrint(const char *line)
{
    printf("%s\n", line);
}

// Unenroll's prompt; no command under test here reaches it.
bool
CliReadConfirmation()
{
    return false;
}

// Not exercised by any command under test here (the sdk reads the
// enrolment token), so a fixed "no input" answer is enough to let the file link.
bool
CliReadLine(const char * /*prompt*/, std::string & /*line*/)
{
    return false;
}

bool
CliReadInputStr(int argc, const char **argv, int argidx,
                const char * /*msg*/, std::string *val)
{
    if (argidx >= argc)
        return false;
    *val = argv[argidx];
    return true;
}

int
CliPopulateList(CliList &list, const char *cmd)
{
    list.clear();
    FILE *fp = popen(cmd, "r");
    if (!fp)
        return -1;

    char buf[4096];
    while (fgets(buf, sizeof(buf), fp)) {
        std::string line(buf);
        while (!line.empty() && (line.back() == '\n' || line.back() == '\r'))
            line.pop_back();
        list.push_back(line);
    }

    int status = pclose(fp);
    if (status == -1)
        return -1;
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

extern int (*g_TargetsMain)(int, const char**);
extern int (*g_TargetSetMain)(int, const char**);
extern int (*g_TargetUnsetMain)(int, const char**);
extern int (*g_StatusMain)(int, const char**);
extern int (*g_EnrollMain)(int, const char**);

int
main(int argc, char **argv)
{
    if (argc < 2)
        return 2;

    // argv[1] onward becomes the command's own argv, argv[0] being the
    // command word -- the same shape hex_cli hands to a Main function.
    const char **subArgv = const_cast<const char**>(argv + 1);
    int subArgc = argc - 1;

    if (strcmp(argv[1], "targets") == 0)
        return g_TargetsMain(subArgc, subArgv);
    if (strcmp(argv[1], "target_set") == 0)
        return g_TargetSetMain(subArgc, subArgv);
    if (strcmp(argv[1], "target_unset") == 0)
        return g_TargetUnsetMain(subArgc, subArgv);
    if (strcmp(argv[1], "status") == 0)
        return g_StatusMain(subArgc, subArgv);
    // As hex_cli -c: the command's return value is dropped and the process
    // exits 0, so only an explicit exit() reaches the caller.
    if (strcmp(argv[1], "enroll") == 0) {
        g_EnrollMain(subArgc, subArgv);
        return 0;
    }
    return 2;
}
