#!/bin/sh

set -eu

prepare_folders() {
	echo "Preparing folders..."
	mkdir -p /etc/squid-cert /var/cache/squid /var/log/squid /var/lib/squid /run/squid
	chown -R squid:squid /etc/squid-cert /var/cache/squid /var/log/squid /var/lib/squid /run/squid
}

create_cert() {
	if [ ! -f /etc/squid-cert/private.pem ]; then
		echo "Creating certificate..."
		openssl req -x509 -new -newkey rsa:2048 -sha256 -days 3650 -nodes \
			-keyout /etc/squid-cert/private.pem \
			-out /etc/squid-cert/private.pem \
			-subj "/CN=$CN/O=$O/OU=$OU/C=$C" \
			-addext basicConstraints=critical,CA:TRUE \
			-addext keyUsage=critical,keyCertSign,cRLSign

		openssl x509 -in /etc/squid-cert/private.pem \
			-outform DER -out /etc/squid-cert/CA.der

		openssl x509 -inform DER -in /etc/squid-cert/CA.der \
			-out /etc/squid-cert/CA.pem
	else
		echo "Certificate found..."
	fi
	chmod 600 /etc/squid-cert/private.pem
	chmod 644 /etc/squid-cert/CA.*
	chown -R squid:squid /etc/squid-cert
}

check_config() {
	# Squid 7 still parses the removed r3 bump modes, so reject them explicitly.
	if ! squid -k parse -f /etc/squid/squid.conf ||
	   grep -Eq '^[[:space:]]*ssl_bump[[:space:]]+(server-first|client-first)' /etc/squid/squid.conf; then
		echo 'squid.conf failed validation. If this is a squid.conf from r3 or earlier, see "Upgrading from r3" in README.md.' >&2
		exit 78
	fi
}

init_cert_db() {
	echo "Clearing generated certificate db..."
	rm -rf /var/lib/squid/ssl_db
	/usr/lib/squid/security_file_certgen -c -s /var/lib/squid/ssl_db -M 4MB
	chown -R squid:squid /var/lib/squid/ssl_db
}

init_cache() {
	if [ ! -d /var/cache/squid/00 ]; then
		echo "Creating cache folder..."
		squid -z --foreground -f /etc/squid/squid.conf
	fi
}

prepare_folders
create_cert
check_config
init_cert_db
init_cache
echo "Starting squid..."
exec squid -N -f /etc/squid/squid.conf
