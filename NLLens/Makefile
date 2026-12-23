# Convenience targets. `make project` needs XcodeGen:
#   brew install xcodegen

.PHONY: project test clean open smoke

# The generated project is committed, so this is only needed after editing
# project.yml or adding files.
project:
	xcodegen generate

# The core, the server, and the two together.
test:
	swift test
	node --test server/test/*.test.js
	server/e2e/run.sh

# Verifies your Nebius key and model with the exact request the app sends.
#   NEBIUS_API_KEY=... make smoke
smoke:
	./scripts/smoke-test.sh

clean:
	rm -rf .build server/e2e/.build

open:
	open NLLens.xcodeproj
