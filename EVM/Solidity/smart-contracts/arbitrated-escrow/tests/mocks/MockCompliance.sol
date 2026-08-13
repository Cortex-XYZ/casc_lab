// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

import {ICompliance} from "../../contract/ArbitratedEscrow.sol";

/// @title MockCompliance
/// @notice An ERC-3643-shaped compliance gate for tests. An allowlist of permitted addresses;
///         `canTransfer` is true only when both parties are allowed.
/// @dev Stands in for an identity-registry-backed compliance contract. The escrow calls it once,
///      at open, to gate who may take part.
contract MockCompliance is ICompliance {
    mapping(address => bool) public allowed;

    function setAllowed(address who, bool v) external {
        allowed[who] = v;
    }

    function canTransfer(address from, address to, uint256) external view override returns (bool) {
        return allowed[from] && allowed[to];
    }
}
