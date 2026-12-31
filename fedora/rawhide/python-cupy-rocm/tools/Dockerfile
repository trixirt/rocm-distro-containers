# Thin tools test image on top of the shared cupy-test-base (which has the
# python3-cupy-rocm install + the staged tests/ source tree + the pytest
# plugins). tools/run.sh builds the base first if it is missing or older
# than 2 days.
FROM cupy-test-base

COPY test_tools.py /
COPY test.sh /

CMD ["/test.sh"]
