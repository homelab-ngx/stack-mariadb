{
  config,
  lib,
  pkgs,
  ...
}:

# MariaDB 11.4 LTS as a database server for LAN clients.
#
# Network access:
#   Port 3306 is forwarded from the LAN (and any addresses in MARIADB_CLIENTS)
#   by the host's firewall, and linked stacks can reach port 3306 directly.
#   Every TCP/IP connection requires a password; local Unix socket connections
#   inside the stack use unix_socket authentication for root (for stack-shell
#   administration and setup) and mysql (for backups).
#
# Configuration at start:
#   mariadb-configure.service runs after mysql.service on every start or
#   restart of mysql.service. It sets the root password from
#   /run/secrets/MARIADB_ROOT_PASSWORD, drops any anonymous accounts, and
#   creates any databases listed in /run/secrets/MARIADB_DATABASES (comma- or
#   whitespace-separated). Existing databases are never dropped or modified.
#
# Backups:
#   mariadb-dump.service runs mariadb-dump --all-databases (zstd) daily and as
#   the backup prepare unit into /var/backup/mariadb/all.sql.zst.

let
  mariadbPackage = pkgs.mariadb_114;
  mariadb = "${config.services.mysql.package}/bin/mariadb";
  mariadbDump = "${config.services.mysql.package}/bin/mariadb-dump";

  initSql = pkgs.writeText "mariadb-init.sql" ''
    DROP DATABASE IF EXISTS `test`;
  '';

  configure = pkgs.writeShellScript "mariadb-configure" ''
    set -euo pipefail

    pw_file=/run/secrets/MARIADB_ROOT_PASSWORD
    if [ ! -s "$pw_file" ]; then
      echo "mariadb-configure: MARIADB_ROOT_PASSWORD is missing or empty" >&2
      exit 1
    fi

    # Read the root password without placing it in process arguments.
    # With NO_BACKSLASH_ESCAPES enabled in the session, only single quotes need
    # doubling inside SQL string literals.
    pw=$(<"$pw_file")
    q="'"
    escaped_pw=''${pw//"$q"/"$q$q"}

    {
      printf "SET SESSION sql_mode = CONCAT_WS(',', @@sql_mode, 'NO_BACKSLASH_ESCAPES');\n"
      printf "CREATE USER IF NOT EXISTS 'root'@'localhost' IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD('%s');\n" "$escaped_pw"
      printf "ALTER USER 'root'@'localhost' IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD('%s');\n" "$escaped_pw"
      printf "GRANT ALL PRIVILEGES ON *.* TO 'root'@'localhost' WITH GRANT OPTION;\n"
      printf "CREATE USER IF NOT EXISTS 'root'@'%%' IDENTIFIED VIA mysql_native_password USING PASSWORD('%s');\n" "$escaped_pw"
      printf "ALTER USER 'root'@'%%' IDENTIFIED VIA mysql_native_password USING PASSWORD('%s');\n" "$escaped_pw"
      printf "GRANT ALL PRIVILEGES ON *.* TO 'root'@'%%' WITH GRANT OPTION;\n"
      printf "DROP USER IF EXISTS 'root'@'127.0.0.1', 'root'@'::1';\n"
    } | ${mariadb} --batch --user=root

    # Remove any anonymous users so every network connection requires a user
    # and password.
    anon_sql=$(${mariadb} --batch --skip-column-names --user=root \
      -e "SELECT CONCAT('DROP USER ', QUOTE(User), '@', QUOTE(Host), ';') FROM mysql.global_priv WHERE CHAR_LENGTH(User) = 0;")
    if [ -n "$anon_sql" ]; then
      printf '%s\n' "$anon_sql" | ${mariadb} --batch --user=root
    fi

    # Create any databases listed in MARIADB_DATABASES. Never drop existing ones.
    dbs_file=/run/secrets/MARIADB_DATABASES
    if [ -s "$dbs_file" ]; then
      raw_dbs=$(<"$dbs_file")
      raw_dbs=''${raw_dbs//,/ }
      set -f
      for db in $raw_dbs; do
        if [[ ! "$db" =~ ^[a-zA-Z_][a-zA-Z0-9_-]{0,63}$ ]]; then
          echo "mariadb-configure: invalid database name: $db" >&2
          exit 1
        fi
        printf 'CREATE DATABASE IF NOT EXISTS `%s`;\n' "$db" \
          | ${mariadb} --batch --user=root
      done
      set +f
    fi
  '';

  dump = pkgs.writeShellScript "mariadb-dump" ''
    set -euo pipefail
    umask 077

    dir=/var/backup/mariadb
    dest="$dir/all.sql.zst"
    tmp="$dest.tmp"

    trap 'rm -f "$tmp"' ERR
    ${mariadbDump} \
      --user=mysql \
      --all-databases \
      --single-transaction \
      --quick \
      --routines \
      --triggers \
      --events \
      --hex-blob \
      --flush-privileges \
      | ${pkgs.zstd}/bin/zstd -q -T0 -o "$tmp"
    mv -f "$tmp" "$dest"
  '';
in
{
  # Pinned: a new major version needs a dump and restore.
  services.mysql = {
    enable = true;
    package = mariadbPackage;
    initialScript = initSql;

    settings = {
      mysqld = {
        bind-address = "0.0.0.0";
        port = 3306;
        skip-name-resolve = true;
      };
    };
  };

  systemd.services.mariadb-configure = {
    description = "Configure MariaDB root password and databases";
    after = [ "mysql.service" ];
    requires = [ "mysql.service" ];
    partOf = [ "mysql.service" ];
    wantedBy = [
      "multi-user.target"
      "mysql.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = configure;
    };
  };

  # Full server dumps (users, grants and every database) compressed with zstd.
  # The manifest names mariadb-dump.service as the backup prepare unit so a
  # backup run takes a fresh dump before copying.
  systemd.tmpfiles.rules = [
    "d /var/backup/mariadb 0700 mysql mysql - -"
  ];

  systemd.services.mariadb-dump = {
    description = "Dump all MariaDB databases and users";
    after = [ "mysql.service" ];
    requires = [ "mysql.service" ];
    serviceConfig = {
      Type = "oneshot";
      User = "mysql";
      Group = "mysql";
      ExecStart = dump;
    };
  };

  systemd.timers.mariadb-dump = {
    description = "Daily MariaDB dump";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 03:30:00";
      Persistent = true;
    };
  };

  # Keep zstd in the stack shell so operators can decompress dumps with zstdcat.
  environment.systemPackages = [ pkgs.zstd ];
}
