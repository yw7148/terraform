"""Create the dedicated Auth Server schema in the existing Autonomous DB."""

import os
import sys

import oracledb


def main():
    dsn = os.environ["AUTH_DB_DSN"]
    admin_password = os.environ["AUTH_DB_ADMIN_PASSWORD"]
    password = os.environ["AUTH_DB_PASSWORD"]

    if not password or '"' in password or any(ord(char) < 32 for char in password):
        raise ValueError("Set a valid Oracle password for AUTH_SERVER; quotes and control characters are unsupported.")

    # Oracle user-creation DDL does not support a bind variable for a password.
    # The schema name is fixed and the quoted password is checked above.
    with oracledb.connect(user="ADMIN", password=admin_password, dsn=dsn, ssl_server_dn_match=True) as connection:
        with connection.cursor() as cursor:
            cursor.execute("SELECT COUNT(*) FROM ALL_USERS WHERE USERNAME = 'AUTH_SERVER'")
            if cursor.fetchone()[0] == 0:
                cursor.execute(f'CREATE USER AUTH_SERVER IDENTIFIED BY "{password}" DEFAULT TABLESPACE DATA QUOTA 256M ON DATA')

            cursor.execute("GRANT CREATE SESSION, CREATE TABLE, CREATE SEQUENCE TO AUTH_SERVER")

    # Re-running provisioning never resets an existing user's password.
    # Verify the supplied credential before any application deployment uses it.
    with oracledb.connect(user="AUTH_SERVER", password=password, dsn=dsn, ssl_server_dn_match=True):
        pass

    print("AUTH_SERVER schema is ready.")


if __name__ == "__main__":
    try:
        main()
    except oracledb.Error as error:
        # Do not print Oracle SQL text or credentials in a provisioning log.
        code = getattr(error.args[0], "full_code", "unknown")
        print(f"AUTH_SERVER schema provisioning failed ({code}). Check the DB credentials, ACL and grants.", file=sys.stderr)
        sys.exit(1)
    except (KeyError, ValueError):
        print("AUTH_SERVER schema provisioning requires valid administrator and application DB credentials.", file=sys.stderr)
        sys.exit(1)
