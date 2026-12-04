GalaxyIOS 1.44 · Studio 1.35

**Installing the runtime works with the newest OneOS.** Its root script now also records the runtime's own kernel when it finishes a runtime install (three more values). GalaxyIOS's runtime brings no kernel of its own, so Studio and GalaxyIOS give "none" for the three when the root script asks for them. Older OneOS keeps working as before.
