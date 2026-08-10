// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

interface Vm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function assume(bool condition) external;
    function deal(address account, uint256 newBalance) external;
    function expectEmit(bool checkTopic1, bool checkTopic2, bool checkTopic3, bool checkData, address emitter) external;
    function getRecordedLogs() external returns (Log[] memory logs);
    function parseBytes(string calldata value) external pure returns (bytes memory);
    function prank(address messageSender) external;
    function readFile(string calldata path) external view returns (string memory);
    function recordLogs() external;
    function warp(uint256 newTimestamp) external;
}

contract ForceEther {
    constructor() payable {}

    function sendTo(address payable target) external {
        selfdestruct(target);
    }
}

contract BuyerActor {
    bytes4 private constant FUND_SELECTOR = 0xb60d4288;
    bytes4 private constant RELEASE_SELECTOR = 0x86d1a69f;
    bytes4 private constant REFUND_SELECTOR = 0xea44ea80;

    address public escrow;
    uint256 public amount;
    bool public rejectPayment;
    bool public reenterRefund;
    bool public reentrySucceeded;
    bytes4 public reentryError;
    uint256 public receiveCount;

    function deploy(bytes memory creationCode, address seller, address arbiter, uint256 escrowAmount, uint256 deadline)
        external
        returns (address deployed)
    {
        bytes memory initCode = bytes.concat(creationCode, abi.encode(seller, arbiter, escrowAmount, deadline));

        assembly ("memory-safe") {
            deployed := create(0, add(initCode, 0x20), mload(initCode))
        }

        require(deployed != address(0), "actor deployment failed");
        escrow = deployed;
        amount = escrowAmount;
    }

    function fund() external {
        _execute(FUND_SELECTOR, amount);
    }

    function release() external {
        _execute(RELEASE_SELECTOR, 0);
    }

    function refundAfterExpiry() external {
        _execute(REFUND_SELECTOR, 0);
    }

    function reenterRelease() external {
        _attempt(RELEASE_SELECTOR);
    }

    function setRejectPayment(bool shouldReject) external {
        rejectPayment = shouldReject;
    }

    function setReenterRefund(bool shouldReenter) external {
        reenterRefund = shouldReenter;
    }

    receive() external payable {
        if (rejectPayment) revert("buyer rejects ETH");

        receiveCount++;
        if (reenterRefund) {
            reenterRefund = false;
            _attempt(REFUND_SELECTOR);
        }
    }

    function _execute(bytes4 selector, uint256 value) private {
        (bool success, bytes memory returnData) = escrow.call{value: value}(abi.encodePacked(selector));
        if (!success) {
            assembly ("memory-safe") {
                revert(add(returnData, 0x20), mload(returnData))
            }
        }
        require(returnData.length == 0, "unexpected return data");
    }

    function _attempt(bytes4 selector) private {
        bytes memory returnData;
        (reentrySucceeded, returnData) = escrow.call(abi.encodePacked(selector));
        reentryError = bytes4(0);
        if (returnData.length >= 4) {
            bytes4 errorSelector;
            assembly ("memory-safe") {
                errorSelector := mload(add(returnData, 0x20))
            }
            reentryError = errorSelector;
        }
    }
}

contract SellerActor {
    BuyerActor public buyer;
    bool public rejectPayment;
    bool public reenterRelease;
    uint256 public receiveCount;

    function configure(BuyerActor buyerActor, bool shouldReject, bool shouldReenter) external {
        buyer = buyerActor;
        rejectPayment = shouldReject;
        reenterRelease = shouldReenter;
    }

    receive() external payable {
        if (rejectPayment) revert("seller rejects ETH");

        receiveCount++;
        if (reenterRelease) {
            reenterRelease = false;
            buyer.reenterRelease();
        }
    }
}

contract EscrowFoundationTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    bytes4 private constant FUND_SELECTOR = 0xb60d4288;
    bytes4 private constant RELEASE_SELECTOR = 0x86d1a69f;
    bytes4 private constant REFUND_SELECTOR = 0xea44ea80;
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
    bytes4 private constant DEADLINE_NOT_REACHED = 0x66ec4ee6;
    bytes4 private constant TRANSFER_FAILED = 0x90b8ec18;

    address private constant SELLER = address(0xA11CE);
    address private constant ARBITER = address(0xB0B);
    uint256 private constant AMOUNT = 1 ether;

    bytes private creationCode;
    address private escrow;
    uint256 private deadline;

    event EscrowFunded(address indexed buyer, uint256 amount);
    event EscrowReleased(address indexed seller, uint256 amount);
    event EscrowRefunded(address indexed buyer, uint256 amount);

    receive() external payable {}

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

    function test_releasePaysSellerAndTransitionsToReleased() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);
        uint256 sellerBalanceBefore = SELLER.balance;

        vm.expectEmit(true, false, false, true, escrow);
        emit EscrowReleased(SELLER, AMOUNT);
        _settle(escrow, RELEASE_SELECTOR);

        require(_readStatus(escrow) == 3, "status is not Released");
        require(SELLER.balance == sellerBalanceBefore + AMOUNT, "seller received wrong amount");
        require(escrow.balance == 0, "escrow retained credited ETH");
    }

    function test_refundAtDeadlinePaysBuyerAndTransitionsToRefunded() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);
        vm.warp(deadline);

        vm.expectEmit(true, false, false, true, escrow);
        emit EscrowRefunded(address(this), AMOUNT);
        _settle(escrow, REFUND_SELECTOR);

        require(_readStatus(escrow) == 4, "status is not Refunded");
        require(address(this).balance == AMOUNT, "buyer received wrong amount");
        require(escrow.balance == 0, "escrow retained credited ETH");
    }

    function test_refundAfterDeadlinePaysBuyer() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);
        vm.warp(deadline + 1);

        _settle(escrow, REFUND_SELECTOR);

        require(_readStatus(escrow) == 4, "status is not Refunded");
        require(address(this).balance == AMOUNT, "buyer received wrong amount");
    }

    function test_revertsWhenRefundingImmediatelyBeforeDeadline() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);
        vm.warp(deadline - 1);

        _assertSettlementError(address(this), REFUND_SELECTOR, 0, DEADLINE_NOT_REACHED);
    }

    function test_releaseRemainsAvailableAtDeadline() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);
        vm.warp(deadline);

        _settle(escrow, RELEASE_SELECTOR);

        require(_readStatus(escrow) == 3, "status is not Released");
        require(SELLER.balance == AMOUNT, "seller was not paid");
    }

    function test_rejectsUnauthorizedSettlementCallers() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);

        _assertSettlementError(SELLER, RELEASE_SELECTOR, 0, UNAUTHORIZED);
        _assertSettlementError(ARBITER, RELEASE_SELECTOR, 0, UNAUTHORIZED);
        _assertSettlementError(address(0xC0FFEE), RELEASE_SELECTOR, 0, UNAUTHORIZED);
        _assertSettlementError(SELLER, REFUND_SELECTOR, 0, UNAUTHORIZED);
        _assertSettlementError(ARBITER, REFUND_SELECTOR, 0, UNAUTHORIZED);
        _assertSettlementError(address(0xC0FFEE), REFUND_SELECTOR, 0, UNAUTHORIZED);
    }

    function test_rejectsSettlementFromCreated() public {
        _assertSettlementError(address(this), RELEASE_SELECTOR, 0, INVALID_STATE);
        _assertSettlementError(address(this), REFUND_SELECTOR, 0, INVALID_STATE);
    }

    function test_releasedStateIsTerminal() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);
        _settle(escrow, RELEASE_SELECTOR);

        _assertSettlementError(address(this), RELEASE_SELECTOR, 0, INVALID_STATE);
        _assertSettlementError(address(this), REFUND_SELECTOR, 0, INVALID_STATE);
    }

    function test_refundedStateIsTerminal() public {
        vm.deal(address(this), AMOUNT);
        _fund(escrow, AMOUNT);
        vm.warp(deadline);
        _settle(escrow, REFUND_SELECTOR);

        _assertSettlementError(address(this), RELEASE_SELECTOR, 0, INVALID_STATE);
        _assertSettlementError(address(this), REFUND_SELECTOR, 0, INVALID_STATE);
    }

    function test_releaseRejectsValue() public {
        vm.deal(address(this), AMOUNT + 1 wei);
        _fund(escrow, AMOUNT);

        _assertSettlementError(address(this), RELEASE_SELECTOR, 1 wei, UNEXPECTED_VALUE);
    }

    function test_refundRejectsValue() public {
        vm.deal(address(this), AMOUNT + 1 wei);
        _fund(escrow, AMOUNT);
        vm.warp(deadline);

        _assertSettlementError(address(this), REFUND_SELECTOR, 1 wei, UNEXPECTED_VALUE);
    }

    function test_revertsOnTrailingReleaseCalldata() public {
        _assertRuntimeError(escrow, abi.encodePacked(RELEASE_SELECTOR, bytes32(0)), 0, INVALID_CALLDATA);
    }

    function test_revertsOnTrailingRefundCalldata() public {
        _assertRuntimeError(escrow, abi.encodePacked(REFUND_SELECTOR, bytes32(0)), 0, INVALID_CALLDATA);
    }

    function test_failedSellerTransferRollsBackAndCanRetry() public {
        SellerActor seller = new SellerActor();
        BuyerActor buyer = _deployFundedActorEscrow(address(seller));
        seller.configure(buyer, true, false);
        address actorEscrow = buyer.escrow();

        vm.recordLogs();
        _assertCallError(address(buyer), abi.encodeWithSelector(BuyerActor.release.selector), TRANSFER_FAILED);
        Vm.Log[] memory failedLogs = vm.getRecordedLogs();

        require(failedLogs.length == 0, "failed release emitted an event");
        require(_readStatus(actorEscrow) == 1, "failed release changed state");
        require(actorEscrow.balance == AMOUNT, "failed release changed escrow balance");
        require(address(seller).balance == 0, "rejecting seller received ETH");

        seller.configure(buyer, false, false);
        buyer.release();

        require(_readStatus(actorEscrow) == 3, "retry did not release");
        require(address(seller).balance == AMOUNT, "retry did not pay seller");
    }

    function test_failedBuyerTransferRollsBackAndCanRetry() public {
        BuyerActor buyer = _deployFundedActorEscrow(SELLER);
        address actorEscrow = buyer.escrow();
        buyer.setRejectPayment(true);
        vm.warp(deadline);

        vm.recordLogs();
        _assertCallError(address(buyer), abi.encodeWithSelector(BuyerActor.refundAfterExpiry.selector), TRANSFER_FAILED);
        Vm.Log[] memory failedLogs = vm.getRecordedLogs();

        require(failedLogs.length == 0, "failed refund emitted an event");
        require(_readStatus(actorEscrow) == 1, "failed refund changed state");
        require(actorEscrow.balance == AMOUNT, "failed refund changed escrow balance");
        require(address(buyer).balance == 0, "rejecting buyer received ETH");

        buyer.setRejectPayment(false);
        buyer.refundAfterExpiry();

        require(_readStatus(actorEscrow) == 4, "retry did not refund");
        require(address(buyer).balance == AMOUNT, "retry did not pay buyer");
    }

    function test_reentrantSellerCannotReleaseTwice() public {
        SellerActor seller = new SellerActor();
        BuyerActor buyer = _deployFundedActorEscrow(address(seller));
        seller.configure(buyer, false, true);
        address actorEscrow = buyer.escrow();

        vm.recordLogs();
        buyer.release();
        Vm.Log[] memory settlementLogs = vm.getRecordedLogs();

        require(settlementLogs.length == 1, "release emitted more than once");
        require(_readStatus(actorEscrow) == 3, "status is not Released");
        require(address(seller).balance == AMOUNT, "seller received wrong amount");
        require(seller.receiveCount() == 1, "seller was paid more than once");
        require(!buyer.reentrySucceeded(), "seller reentry succeeded");
        require(buyer.reentryError() == INVALID_STATE, "wrong seller reentry error");
    }

    function test_reentrantBuyerCannotRefundTwice() public {
        BuyerActor buyer = _deployFundedActorEscrow(SELLER);
        address actorEscrow = buyer.escrow();
        buyer.setReenterRefund(true);
        vm.warp(deadline);

        vm.recordLogs();
        buyer.refundAfterExpiry();
        Vm.Log[] memory settlementLogs = vm.getRecordedLogs();

        require(settlementLogs.length == 1, "refund emitted more than once");
        require(_readStatus(actorEscrow) == 4, "status is not Refunded");
        require(address(buyer).balance == AMOUNT, "buyer received wrong amount");
        require(buyer.receiveCount() == 1, "buyer was paid more than once");
        require(!buyer.reentrySucceeded(), "buyer reentry succeeded");
        require(buyer.reentryError() == INVALID_STATE, "wrong buyer reentry error");
    }

    function test_releasePaysOnlyCreditedAmountWhenEthWasForced() public {
        uint256 forcedAmount = 0.25 ether;
        vm.deal(address(this), AMOUNT + forcedAmount);
        ForceEther forceEther = new ForceEther{value: forcedAmount}();
        _fund(escrow, AMOUNT);
        forceEther.sendTo(payable(escrow));
        uint256 sellerBalanceBefore = SELLER.balance;

        _settle(escrow, RELEASE_SELECTOR);

        require(SELLER.balance == sellerBalanceBefore + AMOUNT, "seller received forced ETH");
        require(escrow.balance == forcedAmount, "forced ETH did not remain locked");
        require(_readStatus(escrow) == 3, "status is not Released");
    }

    function test_refundPaysOnlyCreditedAmountWhenEthWasForced() public {
        uint256 forcedAmount = 0.25 ether;
        vm.deal(address(this), AMOUNT + forcedAmount);
        ForceEther forceEther = new ForceEther{value: forcedAmount}();
        _fund(escrow, AMOUNT);
        forceEther.sendTo(payable(escrow));
        vm.warp(deadline);

        _settle(escrow, REFUND_SELECTOR);

        require(address(this).balance == AMOUNT, "buyer received forced ETH");
        require(escrow.balance == forcedAmount, "forced ETH did not remain locked");
        require(_readStatus(escrow) == 4, "status is not Refunded");
    }

    function testFuzz_settlementPaysOnlyCreditedAmount(
        uint256 fuzzAmount,
        uint256 forcedAmount,
        uint256 deadlineDelta,
        bool refundToBuyer
    ) public {
        fuzzAmount = (fuzzAmount % 1_000 ether) + 1;
        forcedAmount %= 10 ether;
        deadlineDelta = (deadlineDelta % 36_500 days) + 1;
        uint256 fuzzDeadline = block.timestamp + deadlineDelta;
        address fuzzEscrow = _deploy(abi.encode(SELLER, ARBITER, fuzzAmount, fuzzDeadline), 0);

        vm.deal(address(this), fuzzAmount + forcedAmount);
        ForceEther forceEther = new ForceEther{value: forcedAmount}();
        _fund(fuzzEscrow, fuzzAmount);
        forceEther.sendTo(payable(fuzzEscrow));

        if (refundToBuyer) {
            vm.warp(fuzzDeadline);
            _settle(fuzzEscrow, REFUND_SELECTOR);
            require(address(this).balance == fuzzAmount, "fuzz buyer payout mismatch");
            require(_readStatus(fuzzEscrow) == 4, "fuzz refund state mismatch");
        } else {
            uint256 sellerBalanceBefore = SELLER.balance;
            _settle(fuzzEscrow, RELEASE_SELECTOR);
            require(SELLER.balance == sellerBalanceBefore + fuzzAmount, "fuzz seller payout mismatch");
            require(_readStatus(fuzzEscrow) == 3, "fuzz release state mismatch");
        }

        require(fuzzEscrow.balance == forcedAmount, "fuzz forced balance mismatch");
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

    function _deployFundedActorEscrow(address actorSeller) private returns (BuyerActor buyer) {
        buyer = new BuyerActor();
        buyer.deploy(creationCode, actorSeller, ARBITER, AMOUNT, deadline);
        vm.deal(address(buyer), AMOUNT);
        buyer.fund();
    }

    function _settle(address target, bytes4 selector) private {
        (bool success, bytes memory returnData) = target.call(abi.encodePacked(selector));

        require(success, "settlement call reverted");
        require(returnData.length == 0, "settlement returned data");
    }

    function _assertSettlementError(address settlementCaller, bytes4 selector, uint256 value, bytes4 expectedError)
        private
    {
        vm.deal(settlementCaller, value + 1 ether);
        uint256 callerBalanceBefore = settlementCaller.balance;
        uint256 escrowBalanceBefore = escrow.balance;
        uint8 statusBefore = _readStatus(escrow);

        vm.prank(settlementCaller);
        _assertRuntimeError(escrow, abi.encodePacked(selector), value, expectedError);

        require(settlementCaller.balance == callerBalanceBefore, "settlement caller balance changed");
        require(escrow.balance == escrowBalanceBefore, "settlement escrow balance changed");
        require(_readStatus(escrow) == statusBefore, "settlement state changed");
    }

    function _assertCallError(address target, bytes memory callData, bytes4 expectedError) private {
        (bool success, bytes memory returnData) = target.call(callData);

        require(!success, "invalid actor call succeeded");
        _assertError(returnData, expectedError);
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
