// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

interface Vm {
    function deal(address account, uint256 newBalance) external;
    function parseBytes(string calldata value) external pure returns (bytes memory);
    function readFile(string calldata path) external view returns (string memory);
}

contract EscrowFoundationTest {
    Vm private constant vm =
        Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    bytes4 private constant STATUS_SELECTOR = 0x200d2ed2;

    address private escrow;

    function setUp() public {
        string memory creationHex = vm.readFile("out/Escrow.bin");
        bytes memory creationCode = vm.parseBytes(creationHex);
        address deployed;

        assembly ("memory-safe") {
            deployed := create(0, add(creationCode, 0x20), mload(creationCode))
        }

        escrow = deployed;
        require(escrow != address(0), "Yul deployment failed");
    }

    function test_deploysRuntimeCode() public view {
        require(escrow.code.length != 0, "runtime code is empty");
    }

    function test_statusReturnsCreated() public view {
        (bool success, bytes memory returnData) =
            escrow.staticcall(abi.encodePacked(STATUS_SELECTOR));

        require(success, "status call reverted");
        require(returnData.length == 32, "incorrect return length");
        require(abi.decode(returnData, (uint8)) == 0, "incorrect initial state");
    }

    function test_revertsOnEmptyCalldata() public {
        (bool success,) = escrow.call("");
        require(!success, "empty calldata succeeded");
    }

    function test_revertsOnUnknownSelector() public {
        (bool success,) = escrow.call(hex"deadbeef");
        require(!success, "unknown selector succeeded");
    }

    function test_revertsOnTrailingCalldata() public {
        (bool success,) = escrow.call(abi.encodePacked(STATUS_SELECTOR, bytes32(0)));
        require(!success, "trailing calldata succeeded");
    }

    function test_revertsWhenStatusReceivesValue() public {
        vm.deal(address(this), 1 wei);

        (bool success,) = escrow.call{value: 1 wei}(abi.encodePacked(STATUS_SELECTOR));
        require(!success, "value-bearing status call succeeded");
    }
}
