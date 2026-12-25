# Thin misc test image. `misc` runs the 171 top-level test/*.py files (test root,
# no subdirectory, no standalone smoke file -- the foreign-accelerator files are
# excluded inside test.sh). Reuses the shared torch-test-base; misc/run.sh
# builds the base if needed.
FROM torch-test-base

COPY test.sh /

CMD ["/test.sh"]
