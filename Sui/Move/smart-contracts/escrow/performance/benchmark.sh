#!/usr/bin/env bash

# Directories
PERF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="${PERF_DIR}/../contract/escrow"
PERF_README="${PERF_DIR}/README.md"

echo "=================================================="
echo " Running Sui Move Gas Profiling & Benchmarks..."
echo "=================================================="

cd "${PACKAGE_DIR}"

# Run test gas statistics
TEST_OUTPUT=$(sui move test --statistics 2>&1)
SUI_VERSION=$(sui --version 2>&1 || echo "sui-cli")
TIMESTAMP=$(date -u +"%Y-%m-%d %H:%M:%S UTC")

# Write updated performance/README.md
cat <<EOF > "${PERF_README}"
# Escrow Performance Benchmarks (Sui Move)

Automated gas profile benchmark report generated on **${TIMESTAMP}**.

## Environment & Tooling
* **Compiler / Toolchain**: \`${SUI_VERSION}\`
* **Benchmarking Command**: \`sui move test --statistics\`
* **Target Environment**: Move 2024 Edition / Sui Move VM

---

## Gas & Computation Profile Output

\`\`\`text
${TEST_OUTPUT}
\`\`\`

---

## Sui Move Storage & Gas Notes

1. **Storage Rebates**:
   * Calling \`id.delete()\` when unpacking \`Escrow\` structs reclaims storage gas rebates, resulting in a gas refund upon swap completion or cancellation.
2. **Dynamic Object Fields (DOF)**:
   * Holding escrowed objects via \`sui::dynamic_object_field\` prevents unnecessary object wrapping penalties while preserving global object discoverability.

---

## How to Verify and Re-run Benchmarks

Anyone can verify these numbers or update the benchmark report locally using any of the following 3 commands:

### Option 1: From the Package Directory (\`contract/escrow/\`)
\`\`\`bash
bash ../../performance/benchmark.sh
# or: ../../performance/benchmark.sh
\`\`\`

### Option 2: From the Performance Directory (\`performance/\`)
\`\`\`bash
cd Sui/Move/smart-contracts/escrow/performance
./benchmark.sh
# or: bash benchmark.sh
\`\`\`

### Option 3: From the Repository Root (\`casc_lab/\`)
\`\`\`bash
bash Sui/Move/smart-contracts/escrow/performance/benchmark.sh
# or: ./Sui/Move/smart-contracts/escrow/performance/benchmark.sh
\`\`\`
EOF

echo "=================================================="
echo " ✅ Benchmarks recorded in performance/README.md"
echo "=================================================="
