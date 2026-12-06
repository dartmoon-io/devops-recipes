#!/bin/bash
set -eu

if [ -n "${POSTGRES_NON_ROOT_USER:-}" ] && [ -n "${POSTGRES_NON_ROOT_PASSWORD:-}" ]; then
	psql -v ON_ERROR_STOP=1 \
		-v app_user="$POSTGRES_NON_ROOT_USER" \
		-v app_password="$POSTGRES_NON_ROOT_PASSWORD" \
		-v app_db="$POSTGRES_DB" \
		--username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-'EOSQL'
		CREATE USER :"app_user" WITH PASSWORD :'app_password';
		GRANT ALL PRIVILEGES ON DATABASE :"app_db" TO :"app_user";
		GRANT CREATE ON SCHEMA public TO :"app_user";
	EOSQL
else
	echo "SETUP INFO: No Environment variables given!"
fi
