ROOT := ../..
CC ?= cc
CFLAGS ?= -O2 -Wall -Wextra -Werror -std=c11

.PHONY: host sim
host: $(ROOT)/build/bar_access

$(ROOT)/build/bar_access: host/bar_access.c
	mkdir -p "$(ROOT)/build"
	$(CC) $(CFLAGS) -o "$@" "$<"

sim:
	python3 sim/run.py
