// Runs the role prompt, and the HA prompt when a hostname is given, on stdin.
// Usage: driver <seed the policy has> [<hostname>]
#include <hex/string_util.h>
#include "include/cli_cubesys.h"
#include "include/cli_cubeha.h"

int main(int argc, char** argv)
{
    CubeSysConfig cfg;
    cfg.seed = argv[1];

    CliCubeSysChanger sysChanger;
    if (!sysChanger.configure(cfg))
        return 1;

    CliCubeHaChanger haChanger;
    if (argc > 2 && !haChanger.configure(&cfg, argv[2]))
        return 1;

    printf("RESULT=[%s]\n", cfg.seed.c_str());
    return 0;
}
