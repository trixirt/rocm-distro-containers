# Thin cpp_api_parity test image on top of the shared torch-test-base (which has the
# python3-torch install + the staged test/ source tree + the pytest plugins).
# cpp_api_parity/run.sh builds the base first if it is missing or older than 2 days.
FROM torch-test-base

COPY test_cpp_api_parity.py /
COPY test.sh /

CMD ["/test.sh"]
