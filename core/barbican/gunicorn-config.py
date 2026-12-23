bind = "unix:/var/lib/barbican/barbican.socket"
user = "barbican"
group = "barbican"
umask = 0o002

timeout = 30
backlog = 2048
keepalive = 2

# A fixed size, not one that follows the CPU count: cpu_count() * 2 started
# 128 workers (about 12 GB) on a 64-CPU control, for an API with little
# traffic. 3 is the cap GetControlWorkers() gives the other API services.
# Sync workers, one request at a time each, as keystone's: barbican's
# policy.init() publishes ENFORCER before it registers the policy rules, so a
# second thread in a fresh worker can fail with PolicyNotRegistered (HTTP 500).
workers = 3
threads = 1

# Logging configuration
loglevel = 'info'
# errorlog = '-'
# accesslog = '-'
accesslog = "/var/log/barbican/barbican_access.log"
errorlog = "/var/log/barbican/barbican_error.log"
