// SPDX-License-Identifier: MIT
//
// Native-ETH escrow with immutable agreement terms.
//
// The outer object is creation code. Four ABI words must be appended to this
// bytecode in this order: seller, arbiter, amount, deadline. The buyer is the
// deploying address.
object "Escrow" {
    code {
        function revertWith(selector) {
            mstore(0, shl(224, selector))
            revert(0, 4)
        }

        // Deployment is not payable.
        if callvalue() {
            // UnexpectedValue()
            revertWith(0x123146a6)
        }

        let runtimeOffset := dataoffset("EscrowRuntime")
        let runtimeSize := datasize("EscrowRuntime")
        let constructorOffset := add(runtimeOffset, runtimeSize)

        // Constructor arguments are appended to the compiled creation bytecode.
        // Reject missing and trailing data so every deployment has one canonical
        // encoding.
        if iszero(eq(codesize(), add(constructorOffset, 0x80))) {
            // InvalidConstructorData()
            revertWith(0x8ff23bd4)
        }

        codecopy(0, constructorOffset, 0x80)

        let sellerWord := mload(0)
        let arbiterWord := mload(0x20)
        let amount := mload(0x40)
        let deadline := mload(0x60)

        // ABI-encoded addresses occupy the low 160 bits of their words.
        if or(shr(160, sellerWord), shr(160, arbiterWord)) {
            // InvalidConstructorData()
            revertWith(0x8ff23bd4)
        }

        let buyer := caller()
        let seller := sellerWord
        let arbiter := arbiterWord

        if or(iszero(seller), iszero(arbiter)) {
            // ZeroAddress()
            revertWith(0xd92e233d)
        }

        if or(eq(buyer, seller), or(eq(buyer, arbiter), eq(seller, arbiter))) {
            // DuplicateParticipant()
            revertWith(0xfbae8805)
        }

        if iszero(amount) {
            // ZeroAmount()
            revertWith(0x1f2a2005)
        }

        if iszero(gt(deadline, timestamp())) {
            // InvalidDeadline()
            revertWith(0x769d11e4)
        }

        // Copy the runtime into memory, then replace its immutable placeholders.
        // The terms live in deployed bytecode rather than contract storage.
        datacopy(0, dataoffset("EscrowRuntime"), datasize("EscrowRuntime"))
        setimmutable(0, "buyer", buyer)
        setimmutable(0, "seller", seller)
        setimmutable(0, "arbiter", arbiter)
        setimmutable(0, "amount", amount)
        setimmutable(0, "deadline", deadline)
        return(0, runtimeSize)
    }

    // The inner object is runtime code. This stage exposes:
    //
    //     fund()
    //     release()
    //     refundAfterExpiry()
    //     status() -> uint8
    //     terms()  -> (address, address, address, uint256, uint256)
    //
    // State is stored in slot 0: Created is 0, Funded is 1, Released is 3,
    // and Refunded is 4.
    object "EscrowRuntime" {
        code {
            function revertWith(selector) {
                mstore(0, shl(224, selector))
                revert(0, 4)
            }

            // A direct ETH transfer has no selector. Keep its error distinct from
            // other malformed calldata even though fund() is payable.
            if iszero(calldatasize()) {
                if callvalue() {
                    // UnexpectedValue()
                    revertWith(0x123146a6)
                }

                // InvalidCalldata()
                revertWith(0x8129bbcd)
            }

            // All current functions take no arguments, so canonical calldata is
            // exactly one four-byte selector.
            if iszero(eq(calldatasize(), 4)) {
                // InvalidCalldata()
                revertWith(0x8129bbcd)
            }

            let selector := shr(224, calldataload(0))

            switch selector
            // bytes4(keccak256("fund()"))
            case 0xb60d4288 {
                if iszero(eq(caller(), loadimmutable("buyer"))) {
                    // Unauthorized()
                    revertWith(0x82b42900)
                }

                if sload(0) {
                    // InvalidState()
                    revertWith(0xbaf3f0f7)
                }

                if iszero(lt(timestamp(), loadimmutable("deadline"))) {
                    // DeadlinePassed()
                    revertWith(0x70f65caa)
                }

                if iszero(eq(callvalue(), loadimmutable("amount"))) {
                    // IncorrectAmount()
                    revertWith(0x69640e72)
                }

                // Commit the transition before publishing it to observers.
                sstore(0, 1)
                mstore(0, loadimmutable("amount"))
                log2(
                    0,
                    0x20,
                    0x511c3b325f63024e6754176648b89f4bab878b1712366d9bf3729c501dcbad79,
                    loadimmutable("buyer")
                )
                return(0, 0)
            }
            default {
                // Every operation other than fund() rejects ETH.
                if callvalue() {
                    // UnexpectedValue()
                    revertWith(0x123146a6)
                }

                switch selector
                // bytes4(keccak256("release()"))
                case 0x86d1a69f {
                    if iszero(eq(caller(), loadimmutable("buyer"))) {
                        // Unauthorized()
                        revertWith(0x82b42900)
                    }

                    if iszero(eq(sload(0), 1)) {
                        // InvalidState()
                        revertWith(0xbaf3f0f7)
                    }

                    // Set the terminal state before transferring ETH. A failed
                    // call reverts this write together with the full operation.
                    sstore(0, 3)
                    let seller := loadimmutable("seller")
                    let amount := loadimmutable("amount")
                    if iszero(call(gas(), seller, amount, 0, 0, 0, 0)) {
                        // TransferFailed()
                        revertWith(0x90b8ec18)
                    }

                    mstore(0, amount)
                    log2(
                        0,
                        0x20,
                        0xe327b247066bdf32cf2493778e3fce4339b69c1e379a3b0dc780779bf67fe155,
                        seller
                    )
                    return(0, 0)
                }
                // bytes4(keccak256("refundAfterExpiry()"))
                case 0xea44ea80 {
                    if iszero(eq(caller(), loadimmutable("buyer"))) {
                        // Unauthorized()
                        revertWith(0x82b42900)
                    }

                    if iszero(eq(sload(0), 1)) {
                        // InvalidState()
                        revertWith(0xbaf3f0f7)
                    }

                    if lt(timestamp(), loadimmutable("deadline")) {
                        // DeadlineNotReached()
                        revertWith(0x66ec4ee6)
                    }

                    // Set the terminal state before transferring ETH. A failed
                    // call reverts this write together with the full operation.
                    sstore(0, 4)
                    let buyer := loadimmutable("buyer")
                    let amount := loadimmutable("amount")
                    if iszero(call(gas(), buyer, amount, 0, 0, 0, 0)) {
                        // TransferFailed()
                        revertWith(0x90b8ec18)
                    }

                    mstore(0, amount)
                    log2(
                        0,
                        0x20,
                        0x894ce7cc354d2a39de53f8dab6b0ad8c5ac65641e68aa2154fdb88bcc387e3dd,
                        buyer
                    )
                    return(0, 0)
                }
                // bytes4(keccak256("status()"))
                case 0x200d2ed2 {
                    // ABI values occupy a complete 32-byte word.
                    mstore(0, sload(0))
                    return(0, 32)
                }
                // bytes4(keccak256("terms()"))
                case 0xd5025625 {
                    mstore(0, loadimmutable("buyer"))
                    mstore(0x20, loadimmutable("seller"))
                    mstore(0x40, loadimmutable("arbiter"))
                    mstore(0x60, loadimmutable("amount"))
                    mstore(0x80, loadimmutable("deadline"))
                    return(0, 0xa0)
                }
                default {
                    // UnknownSelector()
                    revertWith(0xdc66f673)
                }
            }
        }
    }
}
