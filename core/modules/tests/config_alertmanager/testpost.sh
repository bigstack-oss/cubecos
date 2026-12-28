systemctl stop prometheus-alertmanager alert-checker.timer >/dev/null 2>&1
systemctl disable alert-checker.timer >/dev/null 2>&1
rm -f /usr/lib/systemd/system/prometheus-alertmanager.service
rm -f /etc/systemd/system/alert-checker.service /etc/systemd/system/alert-checker.timer
systemctl daemon-reload >/dev/null 2>&1

rm -f /etc/prometheus/alertmanager.yml /etc/prometheus/alertmanager/prefix.tmpl /etc/prometheus/alertmanager/cube.tmpl
rm -f /etc/default/prometheus-alertmanager
if [ -f /tmp/alertmanager_test_user ]; then
    userdel prometheus
    rm -f /tmp/alertmanager_test_user
fi
rm -f /tmp/settings.txt /tmp/commit_alertmanager_*.log
