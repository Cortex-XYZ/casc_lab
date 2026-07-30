// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {ICondition} from "../../contract/ConditionalEscrow.sol";

/// @title MockCondition
/// @notice A controllable `ICondition` for testing the escrow independently of any oracle. `met`
///         drives the true and false branches of a fill; `doRevert` drives the path where a
///         condition contract reverts and the escrow bubbles it.
contract MockCondition is ICondition {
    bool public met;
    bool public doRevert;

    function set(bool met_) external {
        met = met_;
    }

    function setRevert(bool doRevert_) external {
        doRevert = doRevert_;
    }

    function isMet() external view returns (bool) {
        if (doRevert) revert("MockCondition: revert");
        return met;
    }
}
