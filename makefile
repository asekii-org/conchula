PREFIX ?= $(HOME)/.local
DESTDIR ?=
NAME = conchula
SERVICE = conchula-service
# The name scripts written for gum call it by.
ALIAS = gum
CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra
BINDIR = $(DESTDIR)$(PREFIX)/bin
SHAREDIR = $(DESTDIR)$(PREFIX)/share

.PHONY: build service client alias share package install uninstall spec docs examples clean

build: service client alias

service: bin/$(SERVICE)

bin/$(SERVICE): shard.yml shard.lock $(shell find src -name '*.cr') $(shell find share -type f)
	shards build --release --no-debug $(SERVICE)

client: bin/$(NAME)

bin/$(NAME): client/conchula.c
	@mkdir -p bin
	$(CC) $(CFLAGS) -s -o $@ client/conchula.c

alias: bin/$(ALIAS)

# A copy, since packager takes no symbolic links; the client finds the service beside itself.
bin/$(ALIAS): bin/$(NAME)
	install -m755 bin/$(NAME) $@

# Completions and the man page, laid out as under PREFIX/share.
STAGE = build/share
SHARED = bash-completion/completions/$(NAME) zsh/site-functions/_$(NAME) \
	fish/vendor_completions.d/$(NAME).fish man/man1/$(NAME).1 \
	bash-completion/completions/$(ALIAS) zsh/site-functions/_$(ALIAS) \
	fish/vendor_completions.d/$(ALIAS).fish man/man1/$(ALIAS).1

share: build
	install -d $(STAGE)/bash-completion/completions $(STAGE)/zsh/site-functions \
		$(STAGE)/fish/vendor_completions.d $(STAGE)/man/man1
	bin/$(NAME) completion bash > $(STAGE)/bash-completion/completions/$(NAME)
	bin/$(NAME) completion zsh > $(STAGE)/zsh/site-functions/_$(NAME)
	bin/$(NAME) completion fish > $(STAGE)/fish/vendor_completions.d/$(NAME).fish
	bin/$(NAME) man > $(STAGE)/man/man1/$(NAME).1
	printf '. "$${BASH_SOURCE[0]%%/*}/$(NAME)"\ncomplete -o default -F __start_$(NAME) $(ALIAS)\n' \
		> $(STAGE)/bash-completion/completions/$(ALIAS)
	printf '#compdef $(ALIAS)\n_$(NAME) "$$@"\n' > $(STAGE)/zsh/site-functions/_$(ALIAS)
	printf 'complete -c $(ALIAS) -w $(NAME)\n' > $(STAGE)/fish/vendor_completions.d/$(ALIAS).fish
	printf '.so man1/$(NAME).1\n' > $(STAGE)/man/man1/$(ALIAS).1

# Builds dist/conchula-VERSION.tar.gz and .run from packager.json; packager runs `make share` first.
package:
	packager build .

install: share
	install -Dm755 bin/$(SERVICE) $(BINDIR)/$(SERVICE)
	install -Dm755 bin/$(NAME) $(BINDIR)/$(NAME)
	install -Dm755 bin/$(ALIAS) $(BINDIR)/$(ALIAS)
	for f in $(SHARED); do install -Dm644 $(STAGE)/$$f $(SHAREDIR)/$$f || exit 1; done
	@echo "installed $(BINDIR)/$(NAME) and $(BINDIR)/$(SERVICE)"

uninstall:
	rm -f $(BINDIR)/$(NAME) $(BINDIR)/$(ALIAS) $(BINDIR)/$(SERVICE) $(addprefix $(SHAREDIR)/,$(SHARED))

spec: client
	crystal spec

# Runs the examples picked from a list, with the conchula built here first on PATH.
examples: build
	PATH="$(CURDIR)/bin:$$PATH" examples/run.sh

docs:
	crystal docs

clean:
	rm -rf bin build dist docs
