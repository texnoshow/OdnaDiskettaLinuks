.PHONY: image clean

image:
	./scripts/build.sh

clean:
	rm -rf build
