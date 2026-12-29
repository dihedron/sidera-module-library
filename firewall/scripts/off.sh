# off.sh FIREWALL...: firewalld and ufw, now and at each start
for name; do
	case $name in
	firewalld) systemctl disable --now firewalld.service ;;
	ufw) ufw --force disable ;;
	esac
done
