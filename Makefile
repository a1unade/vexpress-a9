IMAGE ?= vexpress-a9:lab
JOBS ?= 4

.PHONY: docker-build docker-run docker-shell docker-check docker-export run check

docker-build:
	docker build --build-arg JOBS=$(JOBS) -t $(IMAGE) .

docker-run:
	docker run --rm -it $(IMAGE)

docker-shell:
	docker run --rm -it $(IMAGE) /bin/bash

docker-check:
	docker run --rm $(IMAGE) python3 src/check.py

docker-export:
	@mkdir -p out
	@set -e; id=$$(docker create $(IMAGE)); \
	trap 'docker rm "$$id" >/dev/null' EXIT; \
	docker cp "$$id:/lab/out/." out/

run:
	sh src/run.sh

check:
	python3 src/check.py
