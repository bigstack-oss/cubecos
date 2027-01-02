// HEX SDK

#include <hex/config_module.h>
#include <hex/config_tuning.h>

CONFIG_TUNING(NET_HOSTNAME, "net.hostname", TUNING_UNPUB, "Set appliance hostname.");

CONFIG_MODULE(net, NULL, NULL, NULL, NULL, NULL);
CONFIG_MODULE(time, NULL, NULL, NULL, NULL, NULL);
CONFIG_MODULE(sshd, NULL, NULL, NULL, NULL, NULL);
