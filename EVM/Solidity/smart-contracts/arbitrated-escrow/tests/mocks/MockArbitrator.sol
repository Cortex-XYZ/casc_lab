// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {IArbitrator, IArbitrable} from "../../contract/ArbitratedEscrow.sol";

/// @title MockArbitrator
/// @notice A minimal ERC-792 arbitrator for tests. Charges a fixed fee, issues sequential dispute
///         ids, and lets a test rule on a dispute, which calls back into the arbitrable contract.
/// @dev The counterpart of the base escrow's adversarial token mocks: a controllable dependency
///      so the dispute paths can be driven deterministically. It records the arbitrable that
///      created each dispute so `giveRuling` can call `rule` back on it, exactly as ERC-792
///      specifies.
contract MockArbitrator is IArbitrator {
    uint256 public cost;
    uint256 public nextDisputeID;
    mapping(uint256 => IArbitrable) public arbitrableOf;

    constructor(uint256 cost_) {
        cost = cost_;
    }

    function setCost(uint256 c) external {
        cost = c;
    }

    function arbitrationCost(bytes calldata) external view override returns (uint256) {
        return cost;
    }

    function createDispute(uint256, bytes calldata)
        external
        payable
        override
        returns (uint256 disputeID)
    {
        require(msg.value >= cost, "MockArbitrator: fee");
        disputeID = nextDisputeID++;
        arbitrableOf[disputeID] = IArbitrable(msg.sender);
    }

    /// @notice Deliver a ruling for a dispute, calling `rule` back on the arbitrable.
    function giveRuling(uint256 disputeID, uint256 ruling) external {
        arbitrableOf[disputeID].rule(disputeID, ruling);
    }
}
