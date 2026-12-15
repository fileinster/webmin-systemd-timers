# Build and test the systemd-timers Webmin module.
#
#   make test     run the unit tests
#   make lint     check every script compiles (needs a Webmin source tree,
#                 fetched to .webmin-src on first use)
#   make dist     build dist/systemd-timers-<version>.wbm.gz

MODULE   := systemd-timers
VERSION  := $(shell sed -n 's/^version=//p' $(MODULE)/module.info)
DIST     := dist/$(MODULE)-$(VERSION).wbm.gz
WEBMIN_SRC ?= .webmin-src

.PHONY: all test lint dist clean

all: test lint dist

test:
	prove -r t/

$(WEBMIN_SRC)/WebminCore.pm:
	git clone --depth 1 https://github.com/webmin/webmin.git $(WEBMIN_SRC)

lint: $(WEBMIN_SRC)/WebminCore.pm
	@cd $(MODULE) && fail=0; \
	for f in *.cgi *.pl; do \
		perl -I$(abspath $(WEBMIN_SRC)) -c $$f 2>&1 | grep -v 'syntax OK$$' && fail=1; \
	done; \
	exit $$fail

dist:
	@mkdir -p dist
	tar --owner=0 --group=0 --sort=name --mode=go-w \
	    --exclude='*~' --exclude='.*' \
	    -czf $(DIST) $(MODULE)
	@echo "Built $(DIST)"

clean:
	rm -rf dist
