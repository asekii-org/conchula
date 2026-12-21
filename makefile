PREFIX ?= $(HOME)/.local
DESTDIR ?=
NAME = gum
BINDIR = $(DESTDIR)$(PREFIX)/bin
SHAREDIR = $(DESTDIR)$(PREFIX)/share
BASHDIR = $(SHAREDIR)/bash-completion/completions
ZSHDIR = $(SHAREDIR)/zsh/site-functions
FISHDIR = $(SHAREDIR)/fish/vendor_completions.d
MANDIR = $(SHAREDIR)/man/man1

.PHONY: build install uninstall spec docs clean

build:
	shards build --release --no-debug

install: build
	install -Dm755 bin/$(NAME) $(BINDIR)/$(NAME)
	install -d $(BASHDIR) $(ZSHDIR) $(FISHDIR) $(MANDIR)
	bin/$(NAME) completion bash > $(BASHDIR)/$(NAME)
	bin/$(NAME) completion zsh > $(ZSHDIR)/_$(NAME)
	bin/$(NAME) completion fish > $(FISHDIR)/$(NAME).fish
	bin/$(NAME) man > $(MANDIR)/$(NAME).1
	@echo "installed $(BINDIR)/$(NAME)"

uninstall:
	rm -f $(BINDIR)/$(NAME) $(BASHDIR)/$(NAME) $(ZSHDIR)/_$(NAME) $(FISHDIR)/$(NAME).fish $(MANDIR)/$(NAME).1

spec:
	crystal spec

docs:
	crystal docs

clean:
	rm -rf bin docs
