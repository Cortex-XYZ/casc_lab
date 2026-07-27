// SPDX-License-Identifier: MIT
//
// Foundation contract for the native-ETH escrow.
//
// The outer object is creation code. It returns the bytes of EscrowRuntime, which
// become the persistent code at the deployed contract address.
object "Escrow" {
    code {
        datacopy(0, dataoffset("EscrowRuntime"), datasize("EscrowRuntime"))
        return(0, datasize("EscrowRuntime"))
    }

    // The inner object is runtime code. This foundation exposes only:
    //
    //     status() -> uint8
    //
    // Created is state 0. Storage-backed state transitions are added separately.
    object "EscrowRuntime" {
        code {
            // No foundation call is payable.
            if callvalue() {
                revert(0, 0)
            }

            // status() takes no arguments, so its canonical calldata is exactly
            // the four-byte function selector.
            if iszero(eq(calldatasize(), 4)) {
                revert(0, 0)
            }

            let selector := shr(224, calldataload(0))

            switch selector
            // bytes4(keccak256("status()"))
            case 0x200d2ed2 {
                // ABI values occupy a complete 32-byte word. State 0 is Created.
                mstore(0, 0)
                return(0, 32)
            }
            default {
                revert(0, 0)
            }
        }
    }
}
