# usage: names.py TARGET   In build/ios: finds every C name the carried Scheme calls. Those of our archives go to
# exports, for the app's linker, and engine/names, for the app's tests. The rest must be the system's.
import os
import re
import subprocess
import sys

target = sys.argv[1]
# Scheme asks for these before it calls them, and iOS, or an H2O without brotli and zstd, has none.
absent = {"accept4", "gnu_get_libc_version", "h2o_compress_brotli_open", "h2o_compress_zstd_open"}
# Tuna's own C gives these to Chez as it starts.
given = {"tuna_request_restart", "tuna_system", "tuna_take_signal", "tuna_wait_signal"}


def run(*command):
    return subprocess.run(command, capture_output=True, text=True, check=True).stdout


ours = set()
for line in run("xcrun", "nm", "-gU", f"{target}/libEngine.a").splitlines():
    parts = line.split()
    if len(parts) == 3 and parts[1] in "TDSB":
        ours.add(parts[2][1:])

system = set()
sdk = run("xcrun", "--sdk", target, "--show-sdk-path").strip()
for name in ("libSystem.tbd", "libobjc.tbd"):
    system |= {word[1:] for word in re.findall(r"[\w$]+", open(f"{sdk}/usr/lib/{name}").read()) if word.startswith("_")}

words, called = set(), {}
for root in ("engine/plugins", "engine/libraries", "engine/source"):
    for folder, _, files in os.walk(root):
        for file in files:
            if file.endswith((".ss", ".sls")):
                text = open(os.path.join(folder, file), errors="replace").read()
                words |= set(re.findall(r'"([A-Za-z_]\w*)"', text))
                for name in re.findall(r'\((?:foreign-procedure|foreign-entry\??)\s[^"]{0,120}?"([A-Za-z_]\w*)"', text):
                    called.setdefault(name, os.path.join(folder, file))

exports = sorted(words & ours)
unknown = {name: file for name, file in called.items() if name not in ours | system | absent | given}
for name, file in sorted(unknown.items()):
    print(f"{file} calls {name}, which neither the app nor iOS has")
if unknown:
    sys.exit(1)
with open("exports", "w") as file:
    file.writelines(f"_{name}\n" for name in exports)
with open("engine/names", "w") as file:
    file.writelines(f"{name}\n" for name in exports)
print(f"{len(exports)} C names of the app's own, {len(called.keys() - ours)} of iOS")
