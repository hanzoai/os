.PHONY: test build check

test:
	hanzo test --cloud --repo hanzoai/os --ref $(shell git rev-parse HEAD)

build:
	hanzo build --cloud --repo hanzoai/os --kind image --ref $(shell git rev-parse HEAD)

check:
	go test -mod=readonly -count=1 -p 2 -timeout 20m ./...
