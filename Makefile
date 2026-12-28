IMAGE ?= mtproxy-alpine
TAG ?= latest

.PHONY: build push clean

clean:
	-docker rmi $(IMAGE):$(TAG)

build:
	docker build -t $(IMAGE):$(TAG) .

push:
	docker push $(IMAGE):$(TAG)
