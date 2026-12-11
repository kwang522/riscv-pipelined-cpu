.PHONY: test soak clean

# Directed tests + 200 random programs
test:
	python3 tools/run_tests.py

# 3000 random programs of 1000 instructions each
soak:
	python3 tools/run_tests.py --random 3000 --length 1000 --seed 10000 --quiet

clean:
	rm -rf build
