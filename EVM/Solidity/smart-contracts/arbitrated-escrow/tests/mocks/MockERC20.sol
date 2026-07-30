// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {MockERC20Base} from "./MockERC20Base.sol";

/// @title MockERC20
/// @notice A compliant EIP-20 token. Returns `true`, reverts on failure.
/// @dev The control. SPEC.md 5.1 supported class.
contract MockERC20 is MockERC20Base {
    constructor(string memory n, string memory s) MockERC20Base(n, s) {}

    function transfer(address to, uint256 amount) public returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) public returns (bool) {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        return true;
    }
}
