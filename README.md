# os

What turns the parts into a system.

| Folder | Contents |
|---|---|
| `updates/` | updates with rollback |
| `debian/`, `packages/` | system packages |
| `image/` | live and installation image |

## Build the packages and the image
Ubuntu 26.04. The repositories lie side by side; missing ones are cloned at the versions listed in [versions.txt](versions.txt).

```bash
bash packages/build.sh
sudo bash image/build.sh ~/packages leven.iso
```
The icon sets come first: `bash ../design/tools/icons/sets.sh`.

Specification: [11. System image](https://github.com/Leven-OS/docs/blob/main/docs/specification/11-system-image.md). Test only in a virtual machine.

Part of [Leven OS](https://github.com/Leven-OS). GPL-3.0-or-later.
