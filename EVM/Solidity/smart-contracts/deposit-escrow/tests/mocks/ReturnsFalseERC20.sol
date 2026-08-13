// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {MockERC20Base} from "./MockERC20Base.sol";

/// @title ReturnsFalseERC20
/// @notice Signals failure by returning `false`. Moves nothing. Never reverts.
/// @dev The token EIP-20 warns about: "Callers MUST handle `false` from
///      `returns (bool success)`. Callers MUST NOT assume that `false` is never
///      returned!" (https://eips.ethereum.org/EIPS/eip-20, quoted in SPEC.md 5.1).
///
///      An escrow that ignores the return value reads this as success and credits a
///      transfer that never happened. E4 requires TransferFailed instead. No silent
///      success.
contract ReturnsFalseERC20 is MockERC20Base {
    constructor(string memory n, string memory s) MockERC20Base(n, s) {}

    function transfer(address, uint256) public pure returns (bool) {
        return false;
    }

    function transferFrom(address, address, uint256) public pure returns (bool) {
        return false;
    }
}
