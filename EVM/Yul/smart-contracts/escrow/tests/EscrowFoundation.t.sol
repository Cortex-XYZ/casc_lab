// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

interface Vm {
    function assume(bool condition) external;
    function deal(address account, uint256 newBalance) external;
    function expectEmit(bool checkTopic1, bool checkTopic2, bool checkTopic3, bool checkData, address emitter) external;
    function parseBytes(string calldata value) external pure returns (bytes memory);
    function prank(address messageSender) external;
    function readFile(string calldata path) external view returns (string memory);
    function warp(uint256 newTimestamp) external;
}

contract ForceEther {
    constructor() payable {}

    function sendTo(address payable target) external {
        selfdestruct(target);
    }
}

contract EscrowFoundationTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    bytes4 private constant FUND_SELECTOR = 0xb60d4288;
    bytes4 private constant STATUS_SELECTOR = 0x200d2ed2;
    bytes4 private constant TERMS_SELECTOR = 0xd5025625;

    bytes4 private constant UNEXPECTED_VALUE = 0x123146a6;
    bytes4 private constant INVALID_CONSTRUCTOR_DATA = 0x8ff23bd4;
    bytes4 private constant ZERO_ADDRESS = 0xd92e233d;
    bytes4 private constant DUPLICATE_PARTICIPANT = 0xfbae8805;
    bytes4 private constant ZERO_AMOUNT = 0x1f2a2005;
    bytes4 private constant INVALID_DEADLINE = 0x769d11e4;
    bytes4 private constant INVALID_CALLDATA = 0x8129bbcd;
    bytes4 private constant UNKNOWN_SELECTOR = 0xdc66f673;
    bytes4 private constant UNAUTHORIZED = 0x82b42900;
    bytes4 private constant INVALID_STATE = 0xbaf3f0f7;
    bytes4 private constant INCORRECT_AMOUNT = 0x69640e72;
    bytes4 private constant DEADLINE_PASSED = 0x70f65caa;

    address private constant SELLER = address(0xA11CE);
    address private constant ARBITER = address(0xB0B);
    uint256 private constant AMOUNT = 1 ether;

    bytes private creationCode;
    address private escrow;
    uint256 private deadline;

    event EscrowFunded(address indexed buyer, uint256 amount);

    function setUp() public {
        vm.warp(1_000_000);

        string memory creationHex = vm.readFile("out/Escrow.bin");
        creationCode = vm.parseBytes(creationHex);
        deadline = block.timestamp + 7 days;
        escrow = _deploy(abi.encode(SELLER, ARBITER, AMOUNT, deadline), 0);
    }

    // This external entry point makes failed CREATE return data observable to
    // tests. It also mirrors a client appending ABI constructor words to the Yul
    // creation bytecode.
    function deployEscrow(bytes calldata constructorArgs) external payable returns (address deployed) {
        bytes memory initCode = bytes.concat(creationCode, constructorArgs);

        assembly ("memory-safe") {
            deployed := create(callvalue(), add(initCode, 0x20), mload(initCode))

            if iszero(deployed) {
                returndatacopy(0, 0, returndatasize())
                revert(0, returndatasize())
            }
        }
    }

    function test_deploysRuntimeCode() public view {
        require(escrow.code.length != 0, "runtime code is empty");
    }

    function test_statusReturnsCreated() public view {
        (bool success, bytes memory returnData) = escrow.staticcall(abi.encodePacked(STATUS_SELECTOR));

        require(success, "status call reverted");
        require(returnData.length == 32, "incorrect return length");
        require(abi.decode(returnData, (uint8)) == 0, "incorrect initial state");
    }

    function test_termsReturnConstructorValues() public view {
        (
            address returnedBuyer,
            address returnedSeller,
            address returnedArbiter,
            uint256 returnedAmount,
            uint256 returnedDeadline
        ) = _readTerms(escrow);

        require(returnedBuyer == address(this), "incorrect buyer");
        require(returnedSeller == SELLER, "incorrect seller");
        require(returnedArbiter == ARBITER, "incorrect arbiter");
        require(returnedAmount == AMOUNT, "incorrect amount");
        require(returnedDeadline == deadline, "incorrect deadline");
    }

    function test_termsReturnFiveAbiWords() public view {
        (bool success, bytes memory returnData) = escrow.staticcall(abi.encodePacked(TERMS_SELECTOR));

        require(success, "terms call reverted");
        require(returnData.length == 160, "incorrect return length");
    }

    function test_deploymentsKeepIndependentTerms() public {
        address secondSeller = address(0xCAFE);
        address secondArbiter = address(0xD00D);
        uint256 secondAmount = 2.5 ether;
        uint256 secondDeadline = block.timestamp + 30 days;
        address secondEscrow = _deploy(abi.encode(secondSeller, secondArbiter, secondAmount, secondDeadline), 0);

        (, address firstReturnedSeller,, uint256 firstReturnedAmount,) = _readTerms(escrow);
        (, address secondReturnedSeller,, uint256 secondReturnedAmount,) = _readTerms(secondEscrow);

        require(firstReturnedSeller == SELLER, "first seller changed");
        require(firstReturnedAmount == AMOUNT, "first amount changed");
        require(secondReturnedSeller == secondSeller, "second seller incorrect");
        require(secondReturnedAmount == secondAmount, "second amount incorrect");
    }

    function test_revertsOnEmptyCalldata() public {
        _assertRuntimeError(escrow, "", 0, INVALID_CALLDATA);
    }

    function test_revertsOnUnknownSelector() public {
        _assertRuntimeError(escrow, hex"deadbeef", 0, UNKNOWN_SELECTOR);
    }

    function test_revertsOnTrailingStatusCalldata() public {
        _assertRuntimeError(escrow, abi.encodePacked(STATUS_SELECTOR, bytes32(0)), 0, INVALID_CALLDATA);
    }

    function test_revertsOnTrailingTermsCalldata() public {
        _assertRuntimeError(escrow, abi.encodePacked(TERMS_SELECTOR, bytes32(0)), 0, INVALID_CALLDATA);
    }

    function test_revertsWhenStatusReceivesValue() public {
        vm.deal(address(this), 1 wei);
        _assertRuntimeError(escrow, abi.encodePacked(STATUS_SELECTOR), 1 wei, UNEXPECTED_VALUE);
    }

    function test_revertsWhenTermsReceiveValue() public {
        vm.deal(address(this), 1 wei);
        _assertRuntimeError(escrow, abi.encodePacked(TERMS_SELECTOR), 1 wei, UNEXPECTED_VALUE);
    }

    function test_revertsWhenDeploymentReceivesValue() public {
        vm.deal(address(this), 1 wei);
        _assertDeploymentError(abi.encode(SELLER, ARBITER, AMOUNT, deadline), 1 wei, UNEXPECTED_VALUE);
    }

    function test_revertsOnMissingConstructorData() public {
        _assertDeploymentError(new bytes(127), 0, INVALID_CONSTRUCTOR_DATA);
    }

    function test_revertsOnTrailingConstructorData() public {
        _assertDeploymentError(
            bytes.concat(abi.encode(SELLER, ARBITER, AMOUNT, deadline), hex"00"), 0, INVALID_CONSTRUCTOR_DATA
        );
    }

    function test_revertsOnNoncanonicalSeller() public {
        uint256 noncanonicalSeller = (uint256(1) << 160) | uint160(SELLER);
        _assertDeploymentError(
            abi.encode(noncanonicalSeller, uint256(uint160(ARBITER)), AMOUNT, deadline), 0, INVALID_CONSTRUCTOR_DATA
        );
    }

    function test_revertsOnNoncanonicalArbiter() public {
        uint256 noncanonicalArbiter = (uint256(1) << 160) | uint160(ARBITER);
        _assertDeploymentError(
            abi.encode(uint256(uint160(SELLER)), noncanonicalArbiter, AMOUNT, deadline), 0, INVALID_CONSTRUCTOR_DATA
        );
    }

    function test_revertsOnZeroSeller() public {
        _assertDeploymentError(abi.encode(address(0), ARBITER, AMOUNT, deadline), 0, ZERO_ADDRESS);
    }

    function test_revertsOnZeroArbiter() public {
        _assertDeploymentError(abi.encode(SELLER, address(0), AMOUNT, deadline), 0, ZERO_ADDRESS);
    }

    function test_revertsWhenBuyerEqualsSeller() public {
        _assertDeploymentError(abi.encode(address(this), ARBITER, AMOUNT, deadline), 0, DUPLICATE_PARTICIPANT);
    }

    function test_revertsWhenBuyerEqualsArbiter() public {
        _assertDeploymentError(abi.encode(SELLER, address(this), AMOUNT, deadline), 0, DUPLICATE_PARTICIPANT);
    }

    function test_revertsWhenSellerEqualsArbiter() public {
        _assertDeploymentError(abi.encode(SELLER, SELLER, AMOUNT, deadline), 0, DUPLICATE_PARTICIPANT);
    }

    function test_revertsOnZeroAmount() public {
        _assertDeploymentError(abi.encode(SELLER, ARBITER, 0, deadline), 0, ZERO_AMOUNT);
    }

    function test_revertsWhenDeadlineIsCurrentTimestamp() public {
        _assertDeploymentError(abi.encode(SELLER, ARBITER, AMOUNT, block.timestamp), 0, INVALID_DEADLINE);
    }

    function test_revertsWhenDeadlineIsInThePast() public {
        _assertDeploymentError(abi.encode(SELLER, ARBITER, AMOUNT, block.timestamp - 1), 0, INVALID_DEADLINE);
    }

    function test_fundStoresExactAmountAndTransitionsToFunded() public {
        vm.deal(address(this), AMOUNT);
        vm.expectEmit(true, false, false, true, escrow);
        emit EscrowFunded(address(this), AMOUNT);

        _fund(escrow, AMOUNT);

        require(_readStatus(escrow) == 1, "status is not Funded");
        require(escrow.balance == AMOUNT, "incorrect escrow balance");
        require(address(this).balance == 0, "buyer balance not debited");
    }

    function test_revertsWhenSellerFunds() public {
        _assertFundingError(SELLER, AMOUNT, UNAUTHORIZED);
    }

    function test_revertsWhenArbiterFunds() public {
        _assertFundingError(ARBITER, AMOUNT, UNAUTHORIZED);
    }

    function test_revertsWhenUnrelatedAccountFunds() public {
        _assertFundingError(address(0xC0FFEE), AMOUNT, UNAUTHORIZED);
    }

    function test_revertsWhenFundingWithZeroValue() public {
        _assertFundingError(address(this), 0, INCORRECT_AMOUNT);
    }

    function test_revertsWhenFundingWithInsufficientValue() public {
        _assertFundingError(address(this), AMOUNT - 1, INCORRECT_AMOUNT);
    }

    function test_revertsWhenFundingWithExcessiveValue() public {
        _assertFundingError(address(this), AMOUNT + 1, INCORRECT_AMOUNT);
    }

    function test_fundsImmediatelyBeforeDeadline() public {
        vm.warp(deadline - 1);
        vm.deal(address(this), AMOUNT);

        _fund(escrow, AMOUNT);

        require(_readStatus(escrow) == 1, "status is not Funded");
        require(escrow.balance == AMOUNT, "incorrect escrow balance");
    }

    function test_revertsWhenFundingAtDeadline() public {
        vm.warp(deadline);
        _assertFundingError(address(this), AMOUNT, DEADLINE_PASSED);
    }

    function test_revertsWhenFundingAfterDeadline() public {
        vm.warp(deadline + 1);
        _assertFundingError(address(this), AMOUNT, DEADLINE_PASSED);
    }

    function test_revertsWhenFundingTwice() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);

        _assertFundingError(address(this), AMOUNT, INVALID_STATE);

        require(_readStatus(escrow) == 1, "funded state changed");
        require(escrow.balance == AMOUNT, "escrow accepted a second payment");
    }

    function test_revertsOnDirectEthTransfer() public {
        vm.deal(address(this), 1 wei);
        uint256 buyerBalanceBefore = address(this).balance;
        uint256 escrowBalanceBefore = escrow.balance;

        _assertRuntimeError(escrow, "", 1 wei, UNEXPECTED_VALUE);

        require(address(this).balance == buyerBalanceBefore, "buyer balance changed");
        require(escrow.balance == escrowBalanceBefore, "escrow balance changed");
        require(_readStatus(escrow) == 0, "state changed");
    }

    function test_revertsOnTrailingFundCalldata() public {
        _assertRuntimeError(escrow, abi.encodePacked(FUND_SELECTOR, bytes32(0)), 0, INVALID_CALLDATA);
    }

    function test_forcedEthDoesNotChangeFundingAccounting() public {
        uint256 forcedAmount = 0.25 ether;
        vm.deal(address(this), AMOUNT + forcedAmount);
        ForceEther forceEther = new ForceEther{value: forcedAmount}();

        forceEther.sendTo(payable(escrow));

        require(_readStatus(escrow) == 0, "forced ETH changed state");
        require(escrow.balance == forcedAmount, "forced ETH was not received");

        _fund(escrow, AMOUNT);

        require(_readStatus(escrow) == 1, "status is not Funded");
        require(escrow.balance == forcedAmount + AMOUNT, "forced ETH changed credited amount");
    }

    function testFuzz_termsRoundTrip(address fuzzSeller, address fuzzArbiter, uint256 fuzzAmount, uint256 deadlineDelta)
        public
    {
        vm.assume(fuzzSeller != address(0));
        vm.assume(fuzzArbiter != address(0));
        vm.assume(fuzzSeller != address(this));
        vm.assume(fuzzArbiter != address(this));
        vm.assume(fuzzSeller != fuzzArbiter);
        vm.assume(fuzzAmount != 0);

        // Modulo keeps arbitrary uint256 fuzz inputs inside the intended range
        // without relying on the cheatcode's input-ratio restrictions.
        deadlineDelta = (deadlineDelta % 36_500 days) + 1;
        uint256 fuzzDeadline = block.timestamp + deadlineDelta;
        address fuzzEscrow = _deploy(abi.encode(fuzzSeller, fuzzArbiter, fuzzAmount, fuzzDeadline), 0);

        (
            address returnedBuyer,
            address returnedSeller,
            address returnedArbiter,
            uint256 returnedAmount,
            uint256 returnedDeadline
        ) = _readTerms(fuzzEscrow);

        require(returnedBuyer == address(this), "fuzz buyer mismatch");
        require(returnedSeller == fuzzSeller, "fuzz seller mismatch");
        require(returnedArbiter == fuzzArbiter, "fuzz arbiter mismatch");
        require(returnedAmount == fuzzAmount, "fuzz amount mismatch");
        require(returnedDeadline == fuzzDeadline, "fuzz deadline mismatch");
    }

    function _fund(address target, uint256 value) private {
        (bool success, bytes memory returnData) = target.call{value: value}(abi.encodePacked(FUND_SELECTOR));

        require(success, "fund call reverted");
        require(returnData.length == 0, "fund returned data");
    }

    function _readStatus(address target) private view returns (uint8) {
        (bool success, bytes memory returnData) = target.staticcall(abi.encodePacked(STATUS_SELECTOR));

        require(success, "status call reverted");
        require(returnData.length == 32, "incorrect status return length");
        return abi.decode(returnData, (uint8));
    }

    function _assertFundingError(address fundingCaller, uint256 value, bytes4 expectedError) private {
        vm.deal(fundingCaller, value + 1 ether);
        uint256 callerBalanceBefore = fundingCaller.balance;
        uint256 escrowBalanceBefore = escrow.balance;
        uint8 statusBefore = _readStatus(escrow);

        vm.prank(fundingCaller);
        _assertRuntimeError(escrow, abi.encodePacked(FUND_SELECTOR), value, expectedError);

        require(fundingCaller.balance == callerBalanceBefore, "caller balance changed");
        require(escrow.balance == escrowBalanceBefore, "escrow balance changed");
        require(_readStatus(escrow) == statusBefore, "state changed");
    }

    function _deploy(bytes memory constructorArgs, uint256 value) private returns (address) {
        return this.deployEscrow{value: value}(constructorArgs);
    }

    function _readTerms(address target)
        private
        view
        returns (address buyer, address seller, address arbiter, uint256 amount, uint256 returnedDeadline)
    {
        (bool success, bytes memory returnData) = target.staticcall(abi.encodePacked(TERMS_SELECTOR));

        require(success, "terms call reverted");
        require(returnData.length == 160, "incorrect terms return length");
        return abi.decode(returnData, (address, address, address, uint256, uint256));
    }

    function _assertDeploymentError(bytes memory constructorArgs, uint256 value, bytes4 expectedError) private {
        (bool success, bytes memory returnData) =
            address(this).call{value: value}(abi.encodeCall(this.deployEscrow, (constructorArgs)));

        require(!success, "invalid deployment succeeded");
        _assertError(returnData, expectedError);
    }

    function _assertRuntimeError(address target, bytes memory callData, uint256 value, bytes4 expectedError) private {
        (bool success, bytes memory returnData) = target.call{value: value}(callData);

        require(!success, "invalid runtime call succeeded");
        _assertError(returnData, expectedError);
    }

    function _assertError(bytes memory returnData, bytes4 expectedError) private pure {
        require(returnData.length == 4, "incorrect error length");

        bytes4 actualError;
        assembly ("memory-safe") {
            actualError := mload(add(returnData, 0x20))
        }

        require(actualError == expectedError, "incorrect error selector");
    }
}
