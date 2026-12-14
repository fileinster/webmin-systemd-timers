# install_check.pl

do 'systemd-timers-lib.pl';

# is_installed(mode)
# For mode 1, returns 2 if systemd is in use and the module is configured,
# 1 if installed, 0 if not
sub is_installed
{
return 0 if (!&has_command("systemctl") || !-d "/run/systemd/system");
return $_[0] ? 2 : 1;
}
