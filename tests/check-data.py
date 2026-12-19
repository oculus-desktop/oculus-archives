#!/usr/bin/env python3
"""The desktop file, the contracts and the chooser open the same types (data/mime-types)."""
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
types = root.joinpath("data/mime-types").read_text().split()
wanted = "MimeType=" + ";".join(types) + ";"

for name in ("desktop", "extract-all.contract", "extract-to.contract"):
    text = root.joinpath("data/com.oculusdesktop.archives." + name).read_text()
    assert wanted in text.splitlines(), name + " does not list data/mime-types"

vala = root.joinpath("src/MimeTypes.vala").read_text()
assert [line.strip().strip(',"') for line in vala.splitlines() if line.startswith('        "')] == types

# What File Roller, which Archives replaces, claimed. What has no Fedora package to read it is not claimed.
file_roller = """application/bzip2 application/gzip application/vnd.android.package-archive application/vnd.ms-cab-compressed
application/vnd.debian.binary-package application/vnd.rar application/x-7z-compressed application/x-7z-compressed-tar
application/x-ace application/x-alz application/x-apple-diskimage application/x-ar application/x-archive application/x-arj
application/x-brotli application/x-bzip-brotli-tar application/x-bzip application/x-bzip-compressed-tar application/x-bzip1
application/x-bzip1-compressed-tar application/x-bzip3 application/x-bzip3-compressed-tar application/x-cabinet
application/x-cd-image application/x-compress application/x-compressed-tar application/x-cpio
application/x-chrome-extension application/x-deb application/x-ear application/x-ms-dos-executable application/x-gtar
application/x-gzip application/x-gzpostscript application/x-java-archive application/x-lha application/x-lhz
application/x-lrzip application/x-lrzip-compressed-tar application/x-lz4 application/x-lzip
application/x-lzip-compressed-tar application/x-lzma application/x-lzma-compressed-tar application/x-lzop
application/x-lz4-compressed-tar application/x-ms-wim application/x-rar application/x-rar-compressed application/x-rpm
application/x-source-rpm application/x-rzip application/x-rzip-compressed-tar application/x-tar application/x-tarz
application/x-tzo application/x-stuffit application/x-war application/x-xar application/x-xz
application/x-xz-compressed-tar application/x-zip application/x-zip-compressed application/x-zstd-compressed-tar
application/x-zoo application/zip application/zstd""".split()
print("Not opened, unlike File Roller:", " ".join(sorted(set(file_roller) - set(types))))
