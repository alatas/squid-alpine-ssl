#!/bin/sh

set -eu

prepare_folders() {
	echo "Preparing folders..."
	mkdir -p /etc/squid-cert /var/cache/squid /var/log/squid /var/lib/squid /run/squid
	rm -f /run/squid/squid.pid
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
		# A user-supplied CA may consist of private.pem only; derive the public files.
		if [ ! -f /etc/squid-cert/CA.der ] || [ ! -f /etc/squid-cert/CA.pem ]; then
			echo "Deriving CA.der and CA.pem from private.pem..."
			openssl x509 -in /etc/squid-cert/private.pem \
				-outform DER -out /etc/squid-cert/CA.der

			openssl x509 -inform DER -in /etc/squid-cert/CA.der \
				-out /etc/squid-cert/CA.pem
		fi
	fi
	chmod 600 /etc/squid-cert/private.pem
	chmod 644 /etc/squid-cert/CA.der /etc/squid-cert/CA.pem
	chown -R squid:squid /etc/squid-cert
}

check_config() {
	# Docker creates a directory when the bind-mounted host file is missing.
	if [ ! -f /etc/squid/nobump.txt ]; then
		echo '/etc/squid/nobump.txt is missing or not a file — copy conf/nobump.txt from the release' >&2
		exit 78
	fi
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
	# Creates only the missing swap directories, so it is safe and fast on every start.
	echo "Checking cache folder..."
	squid -z --foreground -f /etc/squid/squid.conf
}

prepare_folders
create_cert
check_config
init_cert_db
init_cache
echo "Starting squid..."
exec squid -N -d 1 -f /etc/squid/squid.conf
