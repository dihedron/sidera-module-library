#!/bin/sh
# What devstack-stack.service runs, as the user stack: DevStack's stack.sh. One that
# failed before left half a cloud, which unstack.sh takes away first.
set -eu
cd /opt/stack/devstack
if [ -e /opt/stack/.sidera-tried ]; then
	./unstack.sh || :
fi
touch /opt/stack/.sidera-tried
./stack.sh
touch /opt/stack/.sidera-stacked
