// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {MockERC20Base} from "./MockERC20Base.sol";
import {IEscrow} from "../IEscrow.sol";

/// @title ReenteringERC20
/// @notice A token that calls back into the escrow from inside a transfer.
/// @dev SPEC.md section 7 argues that Checks-Effects-Interactions makes a mutex
///      unnecessary, and O1.7 requires that argument be tested rather than trusted:
///      "a malicious token that re-enters every entry point at every hook point".
///      This is that token. Every entry point is reachable through `Mode`.
///
///      The re-entrant call is wrapped in try/catch and the revert data is kept in
///      `lastReentryError`. The outer transfer therefore survives a failed
///      re-entry, which is what lets E7 assert the specific revert reason instead of
///      just observing that the whole transaction died. A real attacker gets exactly
///      this much: one probe, and the freedom to ignore the result.
///
///      `depth` bounds the recursion to one level. Without it E8 does not terminate,
///      because the re-entrant fill triggers another transfer, which re-enters again.
///
///      Hook position: the callback fires AFTER the ledger is updated. That is the
///      ERC777 `tokensReceived` position and the one that favours an attacker, since
///      the token balances already look settled when the escrow is re-entered.
contract ReenteringERC20 is MockERC20Base {
    enum Mode {
        None,
        FillSameId,
        FillOtherId,
        Cancel,
        Create
    }

    address public escrow;
    Mode public mode;
    uint256 public targetId;

    bool public reenterOnTransfer;
    bool public reenterOnTransferFrom;

    uint256 internal depth;

    bool public reentryAttempted;
    bool public reentrySucceeded;
    bytes public lastReentryError;

    constructor(string memory n, string memory s) MockERC20Base(n, s) {}

    /// @param targetId_ For FillSameId this is the order being filled by the outer
    ///        call. For FillOtherId and Cancel it is a different, Open order.
    function configure(
        address escrow_,
        Mode mode_,
        uint256 targetId_,
        bool onTransfer,
        bool onTransferFrom
    ) public {
        escrow = escrow_;
        mode = mode_;
        targetId = targetId_;
        reenterOnTransfer = onTransfer;
        reenterOnTransferFrom = onTransferFrom;
    }

    /// @dev Lets the token act as a taker of its own accord, which E8 needs: the
    ///      re-entrant `fill` runs with `msg.sender == address(this)`.
    function armAsTaker(uint256 amount) public {
        mint(address(this), amount);
        allowance[address(this)][escrow] = type(uint256).max;
    }

    function transfer(address to, uint256 amount) public returns (bool) {
        _transfer(msg.sender, to, amount);
        if (reenterOnTransfer) _reenter();
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) public returns (bool) {
        _spendAllowance(from, msg.sender, amount);
        _transfer(from, to, amount);
        if (reenterOnTransferFrom) _reenter();
        return true;
    }

    function _reenter() internal {
        if (mode == Mode.None || escrow == address(0)) return;
        if (depth != 0) return;

        depth = 1;
        reentryAttempted = true;

        if (mode == Mode.FillSameId || mode == Mode.FillOtherId) {
            try IEscrow(escrow).fill(targetId) {
                reentrySucceeded = true;
            } catch (bytes memory err) {
                lastReentryError = err;
            }
        } else if (mode == Mode.Cancel) {
            try IEscrow(escrow).cancel(targetId) {
                reentrySucceeded = true;
            } catch (bytes memory err) {
                lastReentryError = err;
            }
        } else if (mode == Mode.Create) {
            try IEscrow(escrow).create(address(this), address(this), 1, 1) returns (uint256) {
                reentrySucceeded = true;
            } catch (bytes memory err) {
                lastReentryError = err;
            }
        }

        depth = 0;
    }
}
