# Thin check test image. `check` is a legacy duplicate of the nn family (its old
# test.sh cd'd to test/nn and ran bare pytest). Reuses the shared
# torch-test-base; check/run.sh builds the base if needed.
FROM torch-test-base

COPY test.sh /

CMD ["/test.sh"]
