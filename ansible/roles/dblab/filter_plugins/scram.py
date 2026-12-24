# Turns a Postgres password into the SCRAM-SHA-256 verifier Postgres itself stores in pg_authid, so DbLab's
# snapshot SQL can set a role's password without the plain text ever reaching the VM, a file or a log.
# `ALTER ROLE … PASSWORD 'SCRAM-SHA-256$…'` stores the verifier as-is (Postgres recognises the format).
#
# The salt is derived from the role and password instead of random, so the same inputs always give the same
# verifier: the rendered SQL file only changes when a password does, and re-running the play is a no-op.

import base64
import hashlib
import hmac

ITERATIONS = 4096  # Postgres' default scram_iterations


def scram_sha256(password, role):
    if not isinstance(password, str) or not password:
        raise ValueError("scram_sha256: empty password")
    if not password.isascii():
        # Postgres runs SASLprep on non-ASCII passwords before hashing; this filter doesn't, so refuse
        # rather than produce a verifier the real password would never match.
        raise ValueError("scram_sha256: non-ASCII password for role %s" % role)
    salt = hashlib.sha256(("vritti-dblab-scram:%s:%s" % (role, password)).encode()).digest()[:16]
    salted = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, ITERATIONS)
    client_key = hmac.new(salted, b"Client Key", hashlib.sha256).digest()
    stored_key = hashlib.sha256(client_key).digest()
    server_key = hmac.new(salted, b"Server Key", hashlib.sha256).digest()
    b64 = lambda b: base64.b64encode(b).decode()
    return "SCRAM-SHA-256$%d:%s$%s:%s" % (ITERATIONS, b64(salt), b64(stored_key), b64(server_key))


class FilterModule(object):
    def filters(self):
        return {"scram_sha256": scram_sha256}
