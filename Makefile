# Makefile for aSLACCoder
#
# Build the TUI coding agent and run the test suite.
#
# Usage:
#   make               release build
#   make config=debug  fast debug build (--debug --thin-lto)
#   make test          build and run unit tests
#   make clean         remove build products
#
# Local packages (aslasql, ponypq, ...) live at the project root and are
# resolved with -p. No corral.

PONYC ?= ponyc
BUILD_DIR ?= build

# Project root: where the local packages (aslasql, ...) live.
PKG_PATH ?= $(CURDIR)

SRC_DIR := aslaccoder
binary := $(BUILD_DIR)/aslaccoder
tests_binary := $(BUILD_DIR)/render-test

config ?= release
ifeq ($(config),debug)
	PONYC_FLAGS := --debug --thin-lto
endif

SOURCES := $(shell find $(SRC_DIR) -name "*.pony")

all: $(binary)

$(binary): $(SOURCES)
	$(PONYC) $(PONYC_FLAGS) -p $(PKG_PATH) -o $(BUILD_DIR) -b aslaccoder $(SRC_DIR)

$(tests_binary): $(shell find $(SRC_DIR)/render -name "*.pony")
	$(PONYC) --debug --thin-lto -p $(PKG_PATH) -o $(BUILD_DIR) -b render-test $(SRC_DIR)/render

test: $(tests_binary)
	$(tests_binary)

clean:
	rm -rf $(BUILD_DIR)

.PHONY: all test clean
