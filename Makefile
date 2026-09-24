.PHONY: download-dependencies llscheck luacheck check-stylua stylua test

# Git errors if the repository already exists. We ignore that error.
IGNORE_EXISTING = 2> /dev/null || true

CONFIGURATION = .luarc.json

download-dependencies:
	git clone https://github.com/Bilal2453/luvit-meta.git .dependencies/luvit-meta $(IGNORE_EXISTING)
	git clone https://github.com/LuaCATS/busted.git .dependencies/busted $(IGNORE_EXISTING)
	git clone https://github.com/LuaCATS/luassert.git .dependencies/luassert $(IGNORE_EXISTING)

llscheck: download-dependencies
	VIMRUNTIME="`nvim --clean --headless --cmd 'lua io.write(os.getenv("VIMRUNTIME"))' --cmd 'quit'`" llscheck --configpath $(CONFIGURATION) .

luacheck:
	luacheck lua plugin spec

check-stylua:
	stylua lua plugin spec --color always --check

stylua:
	stylua lua plugin spec

test:
	busted .
