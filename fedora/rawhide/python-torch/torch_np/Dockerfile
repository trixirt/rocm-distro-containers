# Thin torch_np test image on top of the shared torch-test-base (which has the
# python3-torch install + the staged test/ source tree + the pytest plugins).
# torch_np/run.sh builds the base first if it is missing or older than 2 days.
FROM torch-test-base

COPY test_torch_np.py /
COPY test.sh /

CMD ["/test.sh"]
