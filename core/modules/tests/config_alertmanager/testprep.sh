# stand in for what core/alertmanager/alertmanager.mk and EPEL's rpm populate in a real image
mkdir -p /etc/prometheus/alertmanager /etc/default /etc/systemd/system /var/lib/prometheus
cp -f $SRCDIR/../../../alertmanager/cube.tmpl /etc/prometheus/alertmanager/
# EPEL's rpm brings the prometheus user and group (sysusers)
if ! id prometheus >/dev/null 2>&1; then
    useradd -r -M -s /sbin/nologin prometheus && touch /tmp/alertmanager_test_user
fi

# a stand-in unit rather than a mocked systemctl: the jail runs real systemd as PID 1,
# so SystemdCommitService is exercised for real
cat > /usr/lib/systemd/system/prometheus-alertmanager.service <<UNIT
[Unit]
Description=prometheus-alertmanager test stand-in (config_alertmanager unit test)

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/true
UNIT
systemctl daemon-reload

touch /etc/settings.txt
