# Removes the packages that unneeded.sh names. Their configuration files stay.
export DEBIAN_FRONTEND=noninteractive
apt-get -y -q -o DPkg::Lock::Timeout=120 autoremove
