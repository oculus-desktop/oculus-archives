# Archives

The archive tool of Oculus Desktop: browse an archive like a folder, extract some or all of it, add files, and make new
archives. A sandboxed Flatpak (`com.oculusdesktop.archives`) with **no filesystem access**.

## How it reaches files
- Opening an archive: the document portal gives the app that one file.
- Extract and Add in the window: the file chooser portal and drag and drop.
- Right-click in Files: the contracts in `data/`. Contractor gives the app only what was clicked (and, for Extract All,
  a new folder beside the archive), and takes it back when the job's process ends. This needs Oculus Desktop's patched
  Flatpak and Contractor.

## Formats
libarchive reads most; Fedora's `7z` reads encrypted 7z, wim and dmg; `unar` reads what neither does (newer rar, ace,
alz, zoo, StuffIt). Passwords are never put on a command line. Multi-volume archives are not supported: the app is given
one file, and cannot see the other volumes.

## Building
    meson setup build -Dapp=false   # the core and its tests only
    meson test -C build
The tests use `7z`, `unar`, `lsar`, `brotli`, `lzop`, `compress`, `zip` and `python3`.
