# Builds the CIS rules of Ubuntu 26.04 that audit.star scores with:
#
#   sh cis/ubuntu-26.04/content.sh DIRECTORY
#
# It writes DIRECTORY/ssg-ubuntu2604-ds.xml, on this machine, in a container of
# Debian (docker, or what CONTAINER names). No release of ComplianceAsCode has
# these rules yet, so they come from one commit of its development branch. git
# checks what it downloads against the name of the commit.
set -eu

commit=d03edcc05eb4fb81034d358a657045283486d40d

mkdir -p "$1"
out=$(cd "$1" && pwd)
"${CONTAINER:-docker}" run --rm -i -v "$out:/out" debian:13 sh -s "$commit" "$(id -u):$(id -g)" <<'EOF'
set -eu
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update
apt-get -qq install -y --no-install-recommends ca-certificates cmake git libxml2-utils make \
	openscap-scanner openscap-utils python3-jinja2 python3-setuptools python3-yaml xsltproc >/dev/null
git init -q /content
cd /content
git fetch -q --depth 1 https://github.com/ComplianceAsCode/content.git "$1"
git checkout -q FETCH_HEAD
./build_product --datastream-only ubuntu2604 >/tmp/build.log 2>&1 || { tail -n 30 /tmp/build.log >&2; exit 1; }
cp build/ssg-ubuntu2604-ds.xml /out/
chown "$2" /out/ssg-ubuntu2604-ds.xml
EOF
echo "$out/ssg-ubuntu2604-ds.xml"
