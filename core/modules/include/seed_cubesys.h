// CUBE SDK

#ifndef SEED_CUBESYS_H
#define SEED_CUBESYS_H

#include <cstdio>
#include <string>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include "role_cubesys.h"

// overridden by the unit test
#ifndef CUBE_STATE_DIR
#define CUBE_STATE_DIR "/etc/appliance/state"
#endif

#define SEED_CONFIGURED CUBE_STATE_DIR "/configured"
// the seed this node generated, so that a repeated setup offers the same one
#define SEED_GENERATED  CUBE_STATE_DIR "/cube_seed_generated"
// opt-in for a new node of a cluster whose seed is empty
#define SEED_EMPTY_OK   CUBE_STATE_DIR "/cube_seed_empty_ok"

inline static bool SeedIsEmpty(const std::string& seed)
{
    return seed.find_first_not_of(" \t\r\n") == std::string::npos;
}

inline static bool SeedEmptyAllowed()
{
    return access(SEED_EMPTY_OK, F_OK) == 0;
}

inline static std::string SeedReadLine(const char* path)
{
    char buf[128] = "";
    FILE* fin = fopen(path, "re");
    if (fin) {
        if (!fgets(buf, sizeof(buf), fin))
            buf[0] = '\0';
        fclose(fin);
    }
    std::string line(buf);
    return line.substr(0, line.find_first_of("\r\n"));
}

// True for the seed this node generated itself
inline static bool SeedIsGenerated(const std::string& seed)
{
    return !SeedIsEmpty(seed) && seed == SeedReadLine(SEED_GENERATED);
}

// A typed seed is a deliberate one, even when it equals the generated one
inline static void SeedTyped(const std::string& seed)
{
    if (SeedIsGenerated(seed))
        unlink(SEED_GENERATED);
}

// The recorded generated seed, else a new one. Empty if it cannot be recorded.
inline static std::string SeedGenerate()
{
    std::string seed = SeedReadLine(SEED_GENERATED);
    if (!SeedIsEmpty(seed))
        return seed;

    seed = SeedReadLine("/proc/sys/kernel/random/uuid");
    if (SeedIsEmpty(seed))
        return "";

    static const char tmp[] = SEED_GENERATED ".tmp";
    unlink(tmp);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0)
        return "";
    FILE* fout = fdopen(fd, "w");
    if (!fout) {
        close(fd);
        unlink(tmp);
        return "";
    }
    bool ok = fprintf(fout, "%s\n", seed.c_str()) > 0 &&
              fflush(fout) == 0 && fsync(fileno(fout)) == 0;
    ok = (fclose(fout) == 0) && ok;
    if (!ok || rename(tmp, SEED_GENERATED) != 0) {
        unlink(tmp);
        return "";
    }
    return seed;
}

// True for a node that takes the seed of another node: everything but the first control
inline static bool SeedFromPeer(int role, bool ha, const std::string& ctrlHosts, const std::string& hostname)
{
    if (ControlReq(role))
        return true;
    return IsControl(role) && ha && ctrlHosts.substr(0, ctrlHosts.find(',')) != hostname;
}

// Why a node that is not set up yet must not commit this seed; empty if it may.
// A node that is set up keeps whatever seed it has.
inline static std::string SeedRefuseReason(const std::string& seed, int role, bool ha,
                                           const std::string& ctrlHosts, const std::string& hostname)
{
    if (IsUndef(role) || access(SEED_CONFIGURED, F_OK) == 0)
        return "";

    if (SeedIsEmpty(seed)) {
        if (SeedEmptyAllowed())
            return "";
        return "cubesys.seed (secret-seed) is empty: a new node needs a cluster secret seed, "
               "the same on every node of the cluster. To add or restore a node of an existing "
               "cluster whose seed is empty, create " SEED_EMPTY_OK " on this node first";
    }

    if (SeedFromPeer(role, ha, ctrlHosts, hostname) && SeedIsGenerated(seed))
        return "cubesys.seed (secret-seed) was generated on this node, but this node joins a "
               "cluster: specify the secret seed of the first control node";

    return "";
}

#endif /* endif SEED_CUBESYS_H */
