APPLICATIONS_DIR ?= $(HOME)/Applications
APP := dist/AI Usage.app

.PHONY: build run test clean install setup package package-windows

build:
	./Scripts/build-app

run: build
	open "$(APP)"

test:
	swift test --disable-sandbox

clean:
	rm -rf .build dist

install: build
	./Scripts/install-app "$(APPLICATIONS_DIR)"

setup:
	./Scripts/setup-codexbar

package:
	./Scripts/package-dmg

package-windows:
	python3 Windows/package.py
