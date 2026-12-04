GalaxyIOS 1.38 · Studio 1.29

**The image build no longer stops at "Building libdispatch".** libdispatch (swift-6.0.3) turns every warning into an error, and clang 23 warns about two things in its code that older compilers did not (`-Wunused-but-set-global`, a stricter `-Wsign-conversion`). The build now keeps those as warnings; libdispatch builds with clang 23 (checked). Press Do everything again: it carries on from that step.

Also from Studio 1.28: a broken Ubuntu (its disk deleted) is removed and installed fresh, and the Ubuntu you already have is used without a restart.
