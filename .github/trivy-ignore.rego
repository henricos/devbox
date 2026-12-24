package trivy

import rego.v1

default ignore := false

# Kernel headers only: nothing in this package runs, and containers use the
# host's kernel
ignore if input.PkgName == "linux-libc-dev"
