.PHONY: setup run build clean

PROJECT_DIR := $(CURDIR)
APP_DIR := $(PROJECT_DIR)/Parrocchettami

setup:
	bash $(PROJECT_DIR)/setup.sh

build:
	bash "$(PROJECT_DIR)/scripts/build-macos.sh"

run:
	bash "$(PROJECT_DIR)/run.sh"

clean:
	cd $(APP_DIR) && swift package clean
	rm -rf $(PROJECT_DIR)/bin $(PROJECT_DIR)/models
