# Reads a Strongroom-made vault with pycryptomator and compares every file's SHA-256 with the manifest.
# Usage: python -I check_vault.py <pycryptomator checkout> <vault folder> <manifest.json>
import hashlib, json, os, sys, tempfile
sys.path.append(sys.argv[1])
from pycryptomator.cryptomator import Vault

vault_dir, manifest = sys.argv[2], json.load(open(sys.argv[3]))
v = Vault(vault_dir, manifest["password"])
out = tempfile.mkdtemp()
bad = 0
for path, sha in sorted(manifest["files"].items()):
    dest = os.path.join(out, hashlib.md5(path.encode()).hexdigest())
    v.decryptFile(path, dest)
    ok = hashlib.sha256(open(dest, "rb").read()).hexdigest() == sha
    bad += not ok
    print(("OK   " if ok else "FAIL ") + path)
print("all files match" if not bad else f"{bad} file(s) differ")
sys.exit(1 if bad else 0)
