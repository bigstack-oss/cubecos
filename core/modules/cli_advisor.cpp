// CUBE SDK

#include <cstdio>
#include <cstdlib>

#include <sys/stat.h>
#include <unistd.h>


#include <hex/process.h>
#include <hex/log.h>
#include <hex/strict.h>

#include <hex/cli_module.h>
#include <hex/cli_util.h>

// Operator commands for the Cube AI Advisor agent.
//
// A separate mode from "agent", which belongs to the zero-touch install agent
// (phone-home-agent). Two different agents with two different lifetimes: one
// runs during installation, this one is a day-2 daemon a customer enrols
// deliberately.
//
// The work lives in hex_sdk (advisor_enroll, advisor_verify_release); this is
// the thin operator-facing layer, as elsewhere in the CLI.

// A test build aims every path below at a scratch tree by compiling this file
// with -DADVISOR_TEST_TREE, the same technique config_advisor.cpp's own test
// uses. Nothing else defines it, so a normal build gets the real root.
#ifdef ADVISOR_TEST_TREE
#define ADVISOR_ROOT ADVISOR_TEST_TREE
#else
#define ADVISOR_ROOT ""
#endif

static const char* ADVISOR_AGENT = ADVISOR_ROOT "/usr/local/bin/cube-advisor-agent";
static const char* ADVISOR_AGENT_CERT = ADVISOR_ROOT "/etc/cube/advisor-agent/agent.crt";

// hex_cli -c exits 0 whatever a command returns; exit here so a failed
// enrolment exits non-zero. The sdk has already said why.
[[noreturn]] static void
EnrollFailed()
{
    fflush(stdout);
    exit(1);
}

static int
EnrollMain(int argc, const char** argv)
{
    // enroll [force]. The token carries the Advisor's address and CA and the
    // Advisor names the agent release, so the keyword is the only argument.
    if (argc > 2)
        return CLI_INVALID_ARGS;

    std::string force;
    if (argc == 2) {
        if (std::string(argv[1]) != "force") {
            CliPrintf("The only argument, if given, is the word 'force'.");
            return CLI_INVALID_ARGS;
        }
        // Never prompted: replacing a working identity is not something to
        // be walked into by pressing return.
        force = "force";
    }

    // The sdk prompts for the token on this stdin, hidden on a terminal. It
    // never passes through here, argv, the environment or a file.
    if (HexSpawn(0, HEX_SDK, "advisor_enroll_prompt", force.c_str(), NULL) != 0) {
        CliPrintf("Enrolment did not complete.");
        EnrollFailed();
    }
    return CLI_SUCCESS;
}

static int
FingerprintMain(int argc, const char** argv)
{
    if (argc > 1)
        return CLI_INVALID_ARGS;

    // The same eleven numbered groups the Advisor shows; the sdk prints them.
    if (HexSpawn(0, HEX_SDK, "advisor_fingerprint", NULL) != 0)
        return CLI_FAILURE;
    return CLI_SUCCESS;
}

static int
UpgradeMain(int argc, const char** argv)
{
    if (argc > 2 /* [0]="upgrade" [1]="force" */)
        return CLI_INVALID_ARGS;
    std::string force;
    if (argc > 1) {
        if (std::string(argv[1]) != "force") {
            CliPrintf("The argument, if given, must be the word 'force'.");
            return CLI_INVALID_ARGS;
        }
        force = argv[1];
    }
    if (HexSpawn(0, HEX_SDK, "advisor_upgrade", force.c_str(), NULL) != 0)
        return CLI_FAILURE;
    return CLI_SUCCESS;
}

static int
StatusMain(int argc, const char** argv)
{
    if (argc > 1)
        return CLI_INVALID_ARGS;

    // Read separately from whether the agent is installed: a node can hold an
    // allowlist with no agent, and that is worth reporting, not hiding behind
    // a failure below.
    CliList targets;
    if (CliPopulateList(targets, HEX_SDK " advisor_targets_list") == 0)
        CliPrintf("%zu web target(s) allowed through the Advisor.", targets.size());

    if (access(ADVISOR_AGENT, X_OK) != 0) {
        CliPrintf("The Advisor agent is not installed on this node.");
        return CLI_SUCCESS;
    }
    // After an unenroll the binary stays; say so rather than ask it.
    if (access(ADVISOR_AGENT_CERT, F_OK) != 0) {
        CliPrintf("This node is not enrolled with the Advisor.");
        return CLI_SUCCESS;
    }

    // Whether the unit is running, and any repair for it, is the health
    // framework's job (health_advisor_check / health_advisor_repair), not a
    // second thing printed here.
    HexSpawn(0, (char*)ADVISOR_AGENT, "status", NULL);
    // Said here, where an operator looks, rather than only in the agent's log.
    HexSpawn(0, HEX_SDK, "advisor_update_notice", NULL);
    return CLI_SUCCESS;
}

static int
TargetsMain(int argc, const char** argv)
{
    if (argc != 1 /* [0]="targets" */)
        return CLI_INVALID_ARGS;

    // advisor_targets_list prints the allowlist itself; nothing here to
    // reformat or duplicate.
    return HexSpawn(0, HEX_SDK, "advisor_targets_list", NULL) == 0 ? CLI_SUCCESS : CLI_FAILURE;
}

static int
TargetSetMain(int argc, const char** argv)
{
    if (argc != 3 /* [0]="target_set" [1]=name [2]=host:port */)
        return CLI_INVALID_ARGS;

    // Name and address are validated by advisor_targets_set, which also owns
    // the operator-facing refusal text -- not repeated here.
    if (HexSpawn(0, HEX_SDK, "advisor_targets_set", argv[1], argv[2], NULL) != 0)
        return CLI_FAILURE;

    CliPrintf("The Advisor may now reach %s at %s.", argv[1], argv[2]);
    return CLI_SUCCESS;
}

static int
TargetUnsetMain(int argc, const char** argv)
{
    if (argc != 2 /* [0]="target_unset" [1]=name */)
        return CLI_INVALID_ARGS;

    if (HexSpawn(0, HEX_SDK, "advisor_targets_unset", argv[1], NULL) != 0)
        return CLI_FAILURE;

    CliPrintf("%s is no longer reachable through the Advisor.", argv[1]);
    return CLI_SUCCESS;
}

static int
SsoOriginsMain(int argc, const char** argv)
{
    if (argc != 1 /* [0]="sso_origins" */)
        return CLI_INVALID_ARGS;

    // Shows both sources: one withdraws itself when the Advisor stops
    // reporting it, the other only an operator removes.
    return HexSpawn(0, HEX_SDK, "advisor_sso_origins_show", NULL) == 0 ? CLI_SUCCESS : CLI_FAILURE;
}

// The customer's kill switch. The sdk does the work on every node and carries
// on when the Advisor cannot be reached.
static int
UnenrollMain(int argc, const char** argv)
{
    if (argc != 1 /* [0]="unenroll" */)
        return CLI_INVALID_ARGS;

    CliPrint("This stops the Advisor agent on every node of this cluster and deletes each node's Advisor identity.");
    CliPrint("It also removes the Advisor's console login, its certificate authority and its sign-in settings from every node.");
    CliPrint("Cluster logins may be interrupted for a moment while the sign-in settings are removed.");
    CliPrint("The Advisor can no longer reach this cluster until it is enrolled again.");
    if (!CliReadConfirmation())
        return CLI_SUCCESS;

    if (HexSpawn(0, HEX_SDK, "advisor_unenroll", NULL) != 0)
        return CLI_FAILURE;
    return CLI_SUCCESS;
}

// Verifying a downloaded release without installing it. Useful for the offline
// path, where an operator brings a release in on media and wants to know it is
// genuine before doing anything with it.
static int
VerifyMain(int argc, const char** argv)
{
    if (argc != 2 /* [0]="verify" [1]=directory */)
        return CLI_INVALID_ARGS;

    if (HexSpawn(0, HEX_SDK, "advisor_verify_release", argv[1], NULL) != 0) {
        CliPrintf("The release in %s did not verify. Do not install it.", argv[1]);
        return CLI_FAILURE;
    }
    CliPrintf("The release in %s is signed by Bigstack and its artifacts match.", argv[1]);
    return CLI_SUCCESS;
}

CLI_MODE(CLI_TOP_MODE, "advisor",
         "Work with the Cube AI Advisor agent.",
         !HexStrictIsErrorState());

CLI_MODE_COMMAND("advisor", "enroll", EnrollMain, NULL,
    "Install and enrol the Advisor agent on this node; with no token on an enrolled node, enrol the peers that have none.",
    "enroll [force]");

CLI_MODE_COMMAND("advisor", "fingerprint", FingerprintMain, NULL,
    "Print this node's identity fingerprint as the numbered groups the Advisor shows.",
    "fingerprint");

CLI_MODE_COMMAND("advisor", "upgrade", UpgradeMain, NULL,
    "Install the Advisor's current agent release on this node.",
    "upgrade [force]");

CLI_MODE_COMMAND("advisor", "status", StatusMain, NULL,
    "Show whether this node is enrolled with the Advisor, and as which cluster.",
    "status");

CLI_MODE_COMMAND("advisor", "verify", VerifyMain, NULL,
    "Verify a downloaded Advisor release without installing it.",
    "verify <directory>");

CLI_MODE_COMMAND("advisor", "targets", TargetsMain, NULL,
    "List the web endpoints this node will let the Advisor reach.", "targets");

CLI_MODE_COMMAND("advisor", "target_set", TargetSetMain, NULL,
    "Allow the Advisor to reach a web endpoint on this node.", "target_set <name> <host:port>");

CLI_MODE_COMMAND("advisor", "target_unset", TargetUnsetMain, NULL,
    "Stop allowing a web endpoint.", "target_unset <name>");

CLI_MODE_COMMAND("advisor", "unenroll", UnenrollMain, NULL,
    "Cut this cluster off from the Advisor. Enrol again to return.", "unenroll");

CLI_MODE_COMMAND("advisor", "sso_origins", SsoOriginsMain, NULL,
    "List the Advisor console origins Skyline may complete a federated login on.",
    "sso_origins");

