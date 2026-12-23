.PHONY: test test-mac app check clean

# Core and contract tests. Works on Linux; on a Mac it also runs the adapter tests.
test: check
	scripts/test.sh

# Everything, on your own Mac. Fails unless Korean and English are downloaded for Apple Translation.
test-mac: check
	OVERGLOSS_REQUIRE_LANGUAGES=1 OVERGLOSS_PICTURES="$(CURDIR)/dist/pictures" scripts/test.sh --no-parallel
	scripts/build-app.sh
	dist/Overgloss.app/Contents/MacOS/Overgloss --self-test

# dist/Overgloss.app. Set OVERGLOSS_IDENTITY to sign with your certificate.
app:
	scripts/build-app.sh

check:
	scripts/check-network.sh

clean:
	rm -rf .build dist
