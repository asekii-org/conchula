PREFIX ?= $(HOME)/.local
DESTDIR ?=
NAME = gum
SERVICE = gum-service
CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra
BINDIR = $(DESTDIR)$(PREFIX)/bin
SHAREDIR = $(DESTDIR)$(PREFIX)/share

.PHONY: build service client share package install uninstall spec docs examples clean

build: service client

service: bin/$(SERVICE)

bin/$(SERVICE): shard.yml shard.lock $(shell find src -name '*.cr')
	shards build --release --no-debug $(SERVICE)

client: bin/$(NAME)

bin/$(NAME): client/gum.c
	@mkdir -p bin
	$(CC) $(CFLAGS) -s -o $@ client/gum.c

# Completions and the man page, laid out as under PREFIX/share.
STAGE = build/share
SHARED = bash-completion/completions/$(NAME) zsh/site-functions/_$(NAME) \
	fish/vendor_completions.d/$(NAME).fish man/man1/$(NAME).1

share: build
	install -d $(STAGE)/bash-completion/completions $(STAGE)/zsh/site-functions \
		$(STAGE)/fish/vendor_completions.d $(STAGE)/man/man1
	bin/$(NAME) completion bash > $(STAGE)/bash-completion/completions/$(NAME)
	bin/$(NAME) completion zsh > $(STAGE)/zsh/site-functions/_$(NAME)
	bin/$(NAME) completion fish > $(STAGE)/fish/vendor_completions.d/$(NAME).fish
	bin/$(NAME) man > $(STAGE)/man/man1/$(NAME).1

# Builds dist/gum-VERSION.tar.gz and .run from packager.json; packager runs `make share` first.
package:
	packager build .

install: share
	install -Dm755 bin/$(SERVICE) $(BINDIR)/$(SERVICE)
	install -Dm755 bin/$(NAME) $(BINDIR)/$(NAME)
	for f in $(SHARED); do install -Dm644 $(STAGE)/$$f $(SHAREDIR)/$$f || exit 1; done
	@echo "installed $(BINDIR)/$(NAME) and $(BINDIR)/$(SERVICE)"

uninstall:
	rm -f $(BINDIR)/$(NAME) $(BINDIR)/$(SERVICE) $(addprefix $(SHAREDIR)/,$(SHARED))

spec: client
	crystal spec

# Runs the examples picked from a list, with the gum built here first on PATH.
examples: build
	PATH="$(CURDIR)/bin:$$PATH" examples/run.sh

docs:
	crystal docs

clean:
	rm -rf bin build dist docs
