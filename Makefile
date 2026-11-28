# "make test" runs every test and fails if one of them fails.
test:
	@rc=0; for t in tests/*.sh; do echo "== $$t"; sh "$$t" || rc=1; done; exit $$rc

.PHONY: test
