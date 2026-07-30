// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {MockERC20Base} from "./MockERC20Base.sol";

/// @title FeeOnTransferERC20
/// @notice Burns `feeBps` of every transfer. The recipient receives less than the
///         sender sent, and the difference is not recoverable by anyone.
/// @dev This is the token class SPEC.md 5.2 says is a real fund-loss bug rather
///      than a documentation gap. An escrow recording the requested amount records
///      100 while 99 arrives, and pays the missing 1 out of some other maker's
///      escrow in the same token.
///
///      `feeBps = 10_000` sends the whole transfer to the fee and delivers zero.
///      That is E15: a non-zero `amountA` whose observed delta is 0, which SPEC.md
///      5.4 requires be rejected with ZeroAmount.
contract FeeOnTransferERC20 is MockERC20Base {
    uint256 public feeBps;

    uint256 internal constant BPS = 10_000;

    constructor(string memory n, string memory s, uint256 feeBps_) MockERC20Base(n, s) {
        require(feeBps_ <= BPS, "FeeOnTransferERC20: bps");
        feeBps = feeBps_;
    }

    function setFeeBps(uint256 v) public {
        require(v <= BPS, "FeeOnTransferERC20: bps");
        feeBps = v;
    }

    /// @dev Fee is burned, not routed to a collector. Burning keeps the escrow's own
    ///      balance the only thing INV-1 has to reason about.
    function _transfer(address from, address to, uint256 amount) internal override {
        uint256 bal = balanceOf[from];
        require(bal >= amount, "MockERC20: balance");

        uint256 fee = (amount * feeBps) / BPS;
        uint256 net = amount - fee;

        unchecked {
            balanceOf[from] = bal - amount;
            balanceOf[to] += net;
            totalSupply -= fee;
        }

        emit Transfer(from, to, net);
        if (fee > 0) emit Transfer(from, address(0), fee);
    }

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
