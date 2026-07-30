// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @title MockERC20Base
/// @notice Ledger and allowance logic shared by every mock token in this suite.
/// @dev Deliberately declares no `transfer` and no `transferFrom`. Each variant
///      declares its own, because the return signature is the thing under test and
///      Solidity cannot override a `returns (bool)` with a `returns ()`.
///
///      `_transfer` is virtual so FeeOnTransferERC20 can take a cut without
///      reimplementing the ledger.
abstract contract MockERC20Base {
    string public name;
    string public symbol;
    uint8 public constant decimals = 18;

    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    constructor(string memory n, string memory s) {
        name = n;
        symbol = s;
    }

    function mint(address to, uint256 amount) public {
        totalSupply += amount;
        unchecked {
            balanceOf[to] += amount;
        }
        emit Transfer(address(0), to, amount);
    }

    function approve(address spender, uint256 amount) public returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    /// @dev Reverts on insufficient balance. This is what backs E16: a maker who
    ///      never approved produces a revert from the token, not from the escrow.
    function _transfer(address from, address to, uint256 amount) internal virtual {
        uint256 bal = balanceOf[from];
        require(bal >= amount, "MockERC20: balance");
        unchecked {
            balanceOf[from] = bal - amount;
            balanceOf[to] += amount;
        }
        emit Transfer(from, to, amount);
    }

    function _spendAllowance(address owner, address spender, uint256 amount) internal {
        if (owner == spender) return;
        uint256 allowed = allowance[owner][spender];
        if (allowed == type(uint256).max) return;
        require(allowed >= amount, "MockERC20: allowance");
        unchecked {
            allowance[owner][spender] = allowed - amount;
        }
    }
}
