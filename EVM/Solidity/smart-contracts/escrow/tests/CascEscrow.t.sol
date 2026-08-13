// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {EscrowSpec} from "./EscrowSpec.t.sol";
import {EscrowInvariants} from "./EscrowInvariants.t.sol";
import {EscrowReentryCreate} from "./EscrowReentryCreate.t.sol";
import {CascEscrow} from "../contract/CascEscrow.sol";

/// @notice CascEscrow's harnesses. They supply `deployEscrow` and, for the spec suite,
///         the seven revert hooks in CascEscrow's custom-error encoding. They do not
///         touch the frozen abstract files.
///
///         These are the same seven hooks NaiveEscrow's harness implements in string
///         encoding. The two encodings differ because SPEC.md 8 rule 3 puts NaiveEscrow
///         on strings and 3.2 puts CascEscrow on custom errors; the reverting condition
///         does not differ, and that is the whole content of rule 1 as amended.
///
///         Unlike the string form, these hooks assert the error arguments too: the id
///         on OrderNotOpen, the id and caller on NotMaker, the token on TransferFailed.
///         A string carries none of that, so the custom-error side of the comparison is
///         strictly the more precise one.

contract CascEscrowSpec is EscrowSpec {
    function deployEscrow() internal override returns (address) {
        return address(new CascEscrow());
    }

    // Expectation hooks.

    function _expectOrderNotOpen(uint256 id) internal override {
        vm.expectRevert(abi.encodeWithSelector(CascEscrow.OrderNotOpen.selector, id));
    }

    function _expectNotMaker(uint256 id, address caller) internal override {
        vm.expectRevert(abi.encodeWithSelector(CascEscrow.NotMaker.selector, id, caller));
    }

    function _expectZeroAmount() internal override {
        vm.expectRevert(CascEscrow.ZeroAmount.selector);
    }

    function _expectZeroAddress() internal override {
        vm.expectRevert(CascEscrow.ZeroAddress.selector);
    }

    function _expectTransferFailed(address token) internal override {
        vm.expectRevert(abi.encodeWithSelector(CascEscrow.TransferFailed.selector, token));
    }

    function _expectAmountOverflow() internal override {
        vm.expectRevert(CascEscrow.AmountOverflow.selector);
    }

    // Decoder hooks. A re-entrant revert CascEscrow raised is the ABI encoding of the
    // custom error and its arguments. These read no state and are `pure`; a `pure`
    // override of the base `view virtual` declaration is allowed and warning-free.

    function _isOrderNotOpen(bytes memory err, uint256 id) internal pure override returns (bool) {
        return keccak256(err) == keccak256(abi.encodeWithSelector(CascEscrow.OrderNotOpen.selector, id));
    }

    function _isNotMaker(bytes memory err, uint256 id, address caller)
        internal
        pure
        override
        returns (bool)
    {
        return keccak256(err) == keccak256(abi.encodeWithSelector(CascEscrow.NotMaker.selector, id, caller));
    }
}

contract CascEscrowInvariants is EscrowInvariants {
    function deployEscrow() internal override returns (address) {
        return address(new CascEscrow());
    }
}

contract CascEscrowReentryCreate is EscrowReentryCreate {
    function deployEscrow() internal override returns (address) {
        return address(new CascEscrow());
    }
}
