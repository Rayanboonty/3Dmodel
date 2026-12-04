GalaxyIOS 1.39 · Studio 1.30

**The image build no longer stops at "Building apfs-fuse".** The step now installs what apfs-fuse needs, builds it with gcc, tries up to three times (a download cut short was the usual cause), and if it still fails, shows the real error lines instead of only "exit 1". Press Do everything again: it carries on from that step.

Also from Studio 1.29: libdispatch builds with clang 23.
