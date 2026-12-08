# stack-mariadb

[MariaDB](https://mariadb.org) 11.4 as a database server for clients on your
LAN, as a stack for
[homelab-ngx](https://github.com/homelab-ngx/homelab-ngx).

Other stacks keep their own databases as before. This stack is for machines on
your network, or other stacks you link to it, that need a MariaDB server on
port 3306. Every TCP connection requires a password.

## Getting started

1. Add the stack: `homelab stacks add github:homelab-ngx/stack-mariadb`, or
   Add stack on the dashboard's Stacks page.
2. Set `MARIADB_ROOT_PASSWORD` to the password for the `root` account.
3. Optionally set `MARIADB_DATABASES` to a comma- or space-separated list of
   databases to create at start.
4. Optionally set `MARIADB_CLIENTS` to also allow connections from the VPN,
   the tailnet or specific IPv4 addresses.
5. Approve the grants and start the stack.
6. Connect from a LAN machine on port 3306: `mariadb -h <host address> -u root -p`.

The host's firewall forwards port 3306 from the LAN (and any addresses in
`MARIADB_CLIENTS`) to the stack. Connections from anywhere else are dropped.

## Creating databases and users

For an application database with its own login, connect as `root` and create a
database and a user with access to it:

```sql
CREATE DATABASE myapp;
CREATE USER 'myapp'@'%' IDENTIFIED BY 'choose-a-strong-password';
GRANT ALL PRIVILEGES ON `myapp`.* TO 'myapp'@'%';
```

You can run `mariadb` from any allowed client
(`mariadb -h <host address> -u root -p`) or inside the stack shell
(`homelab stacks shell mariadb`, then `mariadb`). Inside the stack shell, root
connects over the local Unix socket with `unix_socket` authentication and needs
no password.

`MARIADB_DATABASES` creates each listed database if it does not exist yet.
Names must start with a letter or underscore and use only letters, digits,
underscores and hyphens, up to 64 characters. Removing a name from
`MARIADB_DATABASES` leaves the database in place.

Changing `MARIADB_ROOT_PASSWORD` and restarting `mysql.service` (or the stack)
updates the `root` password. Passwords for other users stay as you set them in
MariaDB.

## Connecting from other stacks

A stack cannot reach another stack until you link them. Link a client stack
with `homelab stacks link add <client stack> mariadb`, or on the client
stack's page. The client stack then resolves `mariadb` on port 3306 and
authenticates with a password like any other TCP client.

## Backups and restore

The stack keeps the live database files in `/var/lib/mysql` and writes a full
server dump (users, grants and every database) with `mariadb-dump` to
`/var/backup/mariadb/all.sql.zst` daily at 03:30. When `/var/backup/mariadb`
is included in a backup, the backup run starts `mariadb-dump.service` first so
the dump is current.

To restore from `/var/backup/mariadb/all.sql.zst`, copy the dump file back
into the stack if needed, start the stack, open `homelab stacks shell mariadb`,
and pipe it to `mariadb`:

```sh
zstdcat /var/backup/mariadb/all.sql.zst | mariadb
```

Restart `mysql.service` afterwards if you want the current
`MARIADB_ROOT_PASSWORD` variable to override the restored `root` password.

## Limits

- Pinned to MariaDB 11.4. A future major version upgrade requires a dump and
  restore.
- Connections on port 3306 use plain TCP with no TLS.
- The port grant forwards IPv4 clients only.
- `MARIADB_DATABASES` creates databases and never drops existing ones.

<!-- manifest:start -->
<!-- Made from homelab-stack.json. Change the manifest, not these lines. -->

MariaDB relational database server for LAN clients.

## Services

- [MariaDB](https://mariadb.org) (`mysql.service`): MariaDB server is a community developed fork of MySQL server.

## Grants

You approve each of these before the stack starts.

- Port: 3306/tcp on the host to port 3306 in the stack, from the LAN of the host, the addresses you give in `MARIADB_CLIENTS`. MariaDB connections from the LAN and optional extra clients.

## Variables

| Name | Kind | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `MARIADB_ROOT_PASSWORD` | secret | yes |  | Password for the root account. Applied on every start. |
| `MARIADB_DATABASES` | env | no |  | Optional comma- or space-separated list of databases to create on start. Existing databases are never dropped. |
| `MARIADB_CLIENTS` | address | no |  | Who else may connect on port 3306, besides the LAN: the VPN, the tailnet or other addresses. |

## Backup

The stack recommends these folders. None is backed up until you add it to a backup.

- Database dumps: `/var/backup/mariadb` in the stack.

A backup run starts `mariadb-dump.service` in the stack and waits for it before it copies.

## Health

An update is kept when all of this holds, and rolled back when it does not.

- `mysql.service` is active.
- `mariadb-configure.service` is active.

Manifest version 1.1, built with nixpkgs `nixos-unstable`. Runs on [homelab-ngx](https://github.com/homelab-ngx/homelab-ngx).

<!-- manifest:end -->

## License

MIT, see [LICENSE](LICENSE).
