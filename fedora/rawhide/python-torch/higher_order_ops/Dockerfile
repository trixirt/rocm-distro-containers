# Thin higher_order_ops test image on top of the shared torch-test-base (which has the
# python3-torch install + the staged test/ source tree + the pytest plugins).
# higher_order_ops/run.sh builds the base first if it is missing or older than 2 days.
FROM torch-test-base

COPY test_higher_order_ops.py /
COPY test.sh /

CMD ["/test.sh"]
