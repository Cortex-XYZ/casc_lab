// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {EscrowSpec} from "./EscrowSpec.t.sol";
import {EscrowInvariants} from "./EscrowInvariants.t.sol";
import {EscrowReentryCreate} from "./EscrowReentryCreate.t.sol";
import {NaiveEscrow} from "../contract/NaiveEscrow.sol";

/// @notice NaiveEscrow's harnesses. They supply `deployEscrow` and, for the spec
///         suite, the seven revert hooks in NaiveEscrow's string encoding. They do
///         not touch the frozen abstract files.
///
///         NaiveEscrow reverts with `require` strings (SPEC.md 8 rule 3), so every
///         hook here is a string. CascEscrow's harness will implement the identical
///         hooks in custom-error encoding. That the two encodings differ while the
///         same inputs revert in both is exactly what SPEC.md 8 rule 1 as amended
///         (A3, A9) routes through these hooks.

contract NaiveEscrowSpec is EscrowSpec {
    function deployEscrow() internal override returns (address) {
        return address(new NaiveEscrow());
    }

    // Expectation hooks. String encoding, one per error.

    function _expectOrderNotOpen(uint256) internal override {
        vm.expectRevert(bytes("ORDER_NOT_OPEN"));
    }

    function _expectNotMaker(uint256, address) internal override {
        vm.expectRevert(bytes("NOT_MAKER"));
    }

    function _expectZeroAmount() internal override {
        vm.expectRevert(bytes("ZERO_AMOUNT"));
    }

    function _expectZeroAddress() internal override {
        vm.expectRevert(bytes("ZERO_ADDRESS"));
    }

    function _expectTransferFailed(address) internal override {
        vm.expectRevert(bytes("TRANSFER_FAILED"));
    }

    function _expectAmountOverflow() internal override {
        vm.expectRevert(bytes("AMOUNT_OVERFLOW"));
    }

    // Decoder hooks. A re-entrant revert NaiveEscrow raised is the ABI encoding of
    // Error(string). Compare against that encoding. Kept `view` per A9 even though
    // These bodies are pure. The id and caller are unused here because a string carries
    // neither. A `pure` override of the base `view virtual` declaration is warning-free.

    function _isOrderNotOpen(bytes memory err, uint256) internal pure override returns (bool) {
        return keccak256(err) == keccak256(abi.encodeWithSignature("Error(string)", "ORDER_NOT_OPEN"));
    }

    function _isNotMaker(bytes memory err, uint256, address) internal pure override returns (bool) {
        return keccak256(err) == keccak256(abi.encodeWithSignature("Error(string)", "NOT_MAKER"));
    }
}

contract NaiveEscrowInvariants is EscrowInvariants {
    function deployEscrow() internal override returns (address) {
        return address(new NaiveEscrow());
    }
}

contract NaiveEscrowReentryCreate is EscrowReentryCreate {
    function deployEscrow() internal override returns (address) {
        return address(new NaiveEscrow());
    }
}
