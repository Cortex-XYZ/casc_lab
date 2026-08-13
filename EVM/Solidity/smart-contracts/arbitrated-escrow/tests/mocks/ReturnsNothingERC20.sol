// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {MockERC20Base} from "./MockERC20Base.sol";

/// @title ReturnsNothingERC20
/// @notice Moves tokens correctly and returns no returndata at all.
/// @dev Models USDT and the rest of the pre-EIP-20 cohort. SPEC.md 5.1 is explicit
///      that these are non-compliant with EIP-20 and supported here anyway, because
///      they are deployed and widely held.
///
///      This is the mock that fails a naive `bool ok = token.transfer(...)`: the
///      ABI decoder reverts on empty returndata. The wrapper required by 5.1 must
///      accept empty returndata as success. E3.
contract ReturnsNothingERC20 is MockERC20Base {
    constructor(string memory n, string memory s) MockERC20Base(n, s) {}

    function transfer(address to, uint256 amount) public {
        _transfer(msg.sender, to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
    }
}
