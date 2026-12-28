# DevStack's own code, on the branch $1, as the user stack.
dir=/opt/stack/devstack

check() { [ -f "$dir/stack.sh" ] && [ "$(git -C "$dir" rev-parse --abbrev-ref HEAD)" = "$1" ]; }

apply() {
	# one that was cut short, or of another branch, on a machine without a cloud yet
	rm -rf -- "$dir"
	git clone -q --depth 1 -b "$1" https://opendev.org/openstack/devstack "$dir"
}
