"""Generate a password verifier compatible with Bazarr's Werkzeug login."""
import hashlib
import secrets


def config(password):
    salt = secrets.token_hex(16)
    digest = hashlib.pbkdf2_hmac("sha256", password, salt.encode(), 1000000).hex()
    return f"""auth:
  type: basic
  username: admin
  password: pbkdf2:sha256:1000000${salt}${digest}
"""
