// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {MockERC20Base} from "./MockERC20Base.sol";

/// @title RevertingERC20
/// @notice Reverts on demand, per direction.
/// @dev Each flag is set independently so a token can be made to accept the
///      `create` leg and then fail the `fill` leg. E5 needs exactly that: tokenA
///      must accept `transferFrom` at create and revert on `transfer` at fill.
contract RevertingERC20 is MockERC20Base {
    bool public revertOnTransfer;
    bool public revertOnTransferFrom;

    constructor(string memory n, string memory s) MockERC20Base(n, s) {}

    function setRevertOnTransfer(bool v) public {
        revertOnTransfer = v;
    }

    function setRevertOnTransferFrom(bool v) public {
        revertOnTransferFrom = v;
    }

    function transfer(address to, uint256 amount) public returns (bool) {
        require(!revertOnTransfer, "RevertingERC20: transfer");
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) public returns (bool) {
        require(!revertOnTransferFrom, "RevertingERC20: transferFrom");
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        return true;
    }
}
