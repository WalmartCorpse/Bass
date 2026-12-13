.PHONY: test
test:
	bats tests/bats
	pytest -p no:cacheprovider tests/python || [ $$? -eq 5 ]
