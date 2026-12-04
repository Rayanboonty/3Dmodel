GalaxyIOS 1.37 · Studio 1.28

**Studio repairs a broken Ubuntu by itself.** When Windows still lists an Ubuntu whose disk file (ext4.vhdx) was deleted ("Failed to attach disk … ERROR_FILE_NOT_FOUND"), Studio now removes that empty leftover (there is nothing on it to lose), uses another working Ubuntu if you have one, or installs a fresh Ubuntu-24.04. No restart needed.

Also from Studio 1.27: the Ubuntu you already have is used, a restart is asked for only when WSL itself was just turned on, and Do everything is never hidden.

The app is unchanged apart from the version. Both update themselves.
