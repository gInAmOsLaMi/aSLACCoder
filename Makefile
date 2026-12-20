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
llm_tests_binary := $(BUILD_DIR)/llm-test
tools_tests_binary := $(BUILD_DIR)/tools-test
mcp_tests_binary := $(BUILD_DIR)/mcp-test
sessions_tests_binary := $(BUILD_DIR)/sessions-test
appconfig_tests_binary := $(BUILD_DIR)/appconfig-test

config ?= release
ifeq ($(config),debug)
	PONYC_FLAGS := --debug --thin-lto
endif

# SSL backend selected for the net package's TLS support (http_client).
ssl ?= openssl_3.0.x
SSL_FLAG := -D$(ssl)

SOURCES := $(shell find $(SRC_DIR) -name "*.pony")

all: $(binary)

$(binary): $(SOURCES)
	$(PONYC) $(PONYC_FLAGS) $(SSL_FLAG) -p $(PKG_PATH) -o $(BUILD_DIR) -b aslaccoder $(SRC_DIR)

$(tests_binary): $(shell find $(SRC_DIR)/render -name "*.pony")
	$(PONYC) --debug --thin-lto $(SSL_FLAG) -p $(PKG_PATH) -o $(BUILD_DIR) -b render-test $(SRC_DIR)/render

$(llm_tests_binary): $(shell find llm -name "*.pony")
	$(PONYC) --debug --thin-lto $(SSL_FLAG) -p $(PKG_PATH) -o $(BUILD_DIR) -b llm-test llm

$(tools_tests_binary): $(shell find tools -name "*.pony")
	$(PONYC) --debug --thin-lto $(SSL_FLAG) -p $(PKG_PATH) -o $(BUILD_DIR) -b tools-test tools

$(mcp_tests_binary): $(shell find mcpclient -name "*.pony")
	$(PONYC) --debug --thin-lto $(SSL_FLAG) -p $(PKG_PATH) -o $(BUILD_DIR) -b mcp-test mcpclient

$(sessions_tests_binary): $(shell find sessions -name "*.pony")
	$(PONYC) --debug --thin-lto $(SSL_FLAG) -p $(PKG_PATH) -o $(BUILD_DIR) -b sessions-test sessions

$(appconfig_tests_binary): $(shell find appconfig -name "*.pony")
	$(PONYC) --debug --thin-lto $(SSL_FLAG) -p $(PKG_PATH) -o $(BUILD_DIR) -b appconfig-test appconfig

test: $(tests_binary) $(llm_tests_binary) $(tools_tests_binary) $(mcp_tests_binary) $(sessions_tests_binary) $(appconfig_tests_binary)
	$(tests_binary)
	$(llm_tests_binary)
	$(tools_tests_binary)
	$(mcp_tests_binary)
	$(sessions_tests_binary)
	$(appconfig_tests_binary)

clean:
	rm -rf $(BUILD_DIR)

.PHONY: all test clean
