PREFIX ?= $(HOME)/.local
DESTDIR ?=
NAME = gum
SERVICE = gum-service
CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra
BINDIR = $(DESTDIR)$(PREFIX)/bin
SHAREDIR = $(DESTDIR)$(PREFIX)/share
BASHDIR = $(SHAREDIR)/bash-completion/completions
ZSHDIR = $(SHAREDIR)/zsh/site-functions
FISHDIR = $(SHAREDIR)/fish/vendor_completions.d
MANDIR = $(SHAREDIR)/man/man1

.PHONY: build service client install uninstall spec docs examples clean

build: service client

service: bin/$(SERVICE)

bin/$(SERVICE): shard.yml shard.lock $(shell find src -name '*.cr')
	shards build --release --no-debug $(SERVICE)

client: bin/$(NAME)

bin/$(NAME): client/gum.c
	@mkdir -p bin
	$(CC) $(CFLAGS) -s -o $@ client/gum.c

install: build
	install -Dm755 bin/$(SERVICE) $(BINDIR)/$(SERVICE)
	install -Dm755 bin/$(NAME) $(BINDIR)/$(NAME)
	install -d $(BASHDIR) $(ZSHDIR) $(FISHDIR) $(MANDIR)
	bin/$(NAME) completion bash > $(BASHDIR)/$(NAME)
	bin/$(NAME) completion zsh > $(ZSHDIR)/_$(NAME)
	bin/$(NAME) completion fish > $(FISHDIR)/$(NAME).fish
	bin/$(NAME) man > $(MANDIR)/$(NAME).1
	@echo "installed $(BINDIR)/$(NAME) and $(BINDIR)/$(SERVICE)"

uninstall:
	rm -f $(BINDIR)/$(NAME) $(BINDIR)/$(SERVICE) $(BASHDIR)/$(NAME) $(ZSHDIR)/_$(NAME) $(FISHDIR)/$(NAME).fish $(MANDIR)/$(NAME).1

spec: client
	crystal spec

# Runs the examples picked from a list, with the gum built here first on PATH.
examples: build
	PATH="$(CURDIR)/bin:$$PATH" examples/run.sh

docs:
	crystal docs

clean:
	rm -rf bin docs
