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
    //     status() -> uint8
    //     terms()  -> (address, address, address, uint256, uint256)
    //
    // Created is state 0. Storage-backed state transitions are added separately.
    object "EscrowRuntime" {
        code {
            function revertWith(selector) {
                mstore(0, shl(224, selector))
                revert(0, 4)
            }

            // Read-only escrow calls are not payable.
            if callvalue() {
                // UnexpectedValue()
                revertWith(0x123146a6)
            }

            // Both functions take no arguments, so canonical calldata is exactly
            // one four-byte selector.
            if iszero(eq(calldatasize(), 4)) {
                // InvalidCalldata()
                revertWith(0x8129bbcd)
            }

            let selector := shr(224, calldataload(0))

            switch selector
            // bytes4(keccak256("status()"))
            case 0x200d2ed2 {
                // ABI values occupy a complete 32-byte word. State 0 is Created.
                mstore(0, 0)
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
