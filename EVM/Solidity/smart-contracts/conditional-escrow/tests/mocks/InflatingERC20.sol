// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {MockERC20Base} from "./MockERC20Base.sol";

/// @title InflatingERC20
/// @notice Credits the recipient more than the sender sent. The escrow's balance rises
///         by `amount + bonus` on a transfer of `amount`.
/// @dev Deliberately outside the token class declared in SPEC.md 5.1, and this mock
///      exists to pin one boundary rather than to model a token anyone should support.
///      5.3 already excludes rebasing tokens as unmitigable.
///
///      E19 uses it with `bonus = type(uint128).max` so the observed delta in `create`
///      exceeds `uint128`. Before A12 that case was unspecified: CascEscrow truncated
///      at storage, NaiveEscrow truncated in the getter, and the two diverged on the
///      same input while a shared suite passed. 5.2 as amended requires both to check
///      the bound explicitly and revert `AmountOverflow`.
contract InflatingERC20 is MockERC20Base {
    uint256 public bonus;

    constructor(string memory n, string memory s) MockERC20Base(n, s) {}

    function setBonus(uint256 b) public {
        bonus = b;
    }

    function transfer(address to, uint256 amount) public returns (bool) {
        _transfer(msg.sender, to, amount);
        if (bonus != 0) mint(to, bonus);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) public returns (bool) {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        if (bonus != 0) mint(to, bonus);
        return true;
    }
}
