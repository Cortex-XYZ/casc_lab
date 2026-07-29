# Escrow Performance Benchmarks (Sui Move)

Automated gas profile benchmark report generated on **2026-07-29 13:29:01 UTC**.

## Environment & Tooling
* **Compiler / Toolchain**: `sui 1.73.0-homebrew`
* **Benchmarking Command**: `sui move test --statistics`
* **Target Environment**: Move 2024 Edition / Sui Move VM

---

## Gas & Computation Profile Output

```text
INCLUDING DEPENDENCY MoveStdlib
INCLUDING DEPENDENCY Sui
BUILDING escrow
Running Move unit tests
[ PASS    ] escrow::owned_tests::test_mismatch_object
[ PASS    ] escrow::owned_tests::test_mismatch_sender
[ PASS    ] escrow::owned_tests::test_object_tamper
[ PASS    ] escrow::owned_tests::test_return_to_sender
[ PASS    ] escrow::owned_tests::test_successful_swap
[ PASS    ] escrow::lock_tests::test_lock_key_mismatch
[ PASS    ] escrow::lock_tests::test_lock_unlock
[ PASS    ] escrow::shared_tests::test_mismatch_object
[ PASS    ] escrow::shared_tests::test_mismatch_sender
[ PASS    ] escrow::shared_tests::test_object_tamper
[ PASS    ] escrow::shared_tests::test_return_to_sender
[ PASS    ] escrow::shared_tests::test_return_to_sender_failed_swap
[ PASS    ] escrow::shared_tests::test_successful_swap

Test Statistics:

┌─────────────────────────────────────────────────────────┬────────────┬───────────────────────────┐
│                        Test Name                        │    Time    │         Gas Used          │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::lock_tests::test_lock_key_mismatch              │   0.263    │      49999995000022       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::lock_tests::test_lock_unlock                    │   0.000    │      49999995000016       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::owned_tests::test_mismatch_object               │   0.256    │      49999995000046       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::owned_tests::test_mismatch_sender               │   0.001    │      49999995000046       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::owned_tests::test_object_tamper                 │   0.001    │      49999995000060       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::owned_tests::test_return_to_sender              │   0.000    │      49999995000025       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::owned_tests::test_successful_swap               │   0.001    │      49999995000050       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::shared_tests::test_mismatch_object              │   0.264    │      49999995000033       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::shared_tests::test_mismatch_sender              │   0.000    │      49999995000032       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::shared_tests::test_object_tamper                │   0.000    │      49999995000046       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::shared_tests::test_return_to_sender             │   0.000    │      49999995000024       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::shared_tests::test_return_to_sender_failed_swap │   0.000    │      49999995000035       │
├─────────────────────────────────────────────────────────┼────────────┼───────────────────────────┤
│ escrow::shared_tests::test_successful_swap              │   0.000    │      49999995000042       │
└─────────────────────────────────────────────────────────┴────────────┴───────────────────────────┘

Test result: OK. Total tests: 13; passed: 13; failed: 0
```

---

## Sui Move Storage & Gas Notes

1. **Storage Rebates**:
   * Calling `id.delete()` when unpacking `Escrow` structs reclaims storage gas rebates, resulting in a gas refund upon swap completion or cancellation.
2. **Dynamic Object Fields (DOF)**:
   * Holding escrowed objects via `sui::dynamic_object_field` prevents unnecessary object wrapping penalties while preserving global object discoverability.

---

## How to Verify and Re-run Benchmarks

Anyone can verify these numbers or update the benchmark report locally using any of the following 3 commands:

### Option 1: From the Package Directory (`contract/escrow/`)
```bash
bash ../../performance/benchmark.sh
# or: ../../performance/benchmark.sh
```

### Option 2: From the Performance Directory (`performance/`)
```bash
cd Sui/Move/smart-contracts/escrow/performance
./benchmark.sh
# or: bash benchmark.sh
```

### Option 3: From the Repository Root (`casc_lab/`)
```bash
bash Sui/Move/smart-contracts/escrow/performance/benchmark.sh
# or: ./Sui/Move/smart-contracts/escrow/performance/benchmark.sh
```
