import sys, os, json, hashlib, tempfile, shutil
sys.path.append(sys.argv[1])
from pycryptomator.cryptomator import Vault, init_vault
out = sys.argv[2]; pw = "correct horse fixture"
if os.path.exists(out): shutil.rmtree(out)
os.makedirs(out)
init_vault(out, pw)
v = Vault(out, pw)
src = tempfile.mkdtemp()
files = {
  "/hello.txt": b"Hello from an independent Cryptomator implementation.\n",
  "/empty.txt": b"",
  "/Documents/chunky.bin": bytes((i * 7) % 251 for i in range(100000)),
  "/Documents/exact-chunk.bin": bytes((i * 13) % 256 for i in range(32768)),
  "/Documents/Nested folder/deep.txt": b"three levels down\n",
  "/" + "A very long file name " * 7 + "end.txt": b"long name contents\n",
  "/Café ünïcödé.txt": b"unicode name\n",
}
v.mkdir("/Documents/Nested folder")
v.mkdir("/" + "Long folder name " * 10 + "end")
manifest = {}
for i, (path, data) in enumerate(files.items()):
    p = os.path.join(src, str(i)); open(p, "wb").write(data)
    v.encryptFile(p, path)
    manifest[path] = {"size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
json.dump({"password": pw, "files": manifest, "folders": ["/Documents", "/Documents/Nested folder", "/" + "Long folder name " * 10 + "end"]}, open(os.path.join(os.path.dirname(out), "pycryptomator-manifest.json"), "w"), indent=2)
print("ok", len(files))
