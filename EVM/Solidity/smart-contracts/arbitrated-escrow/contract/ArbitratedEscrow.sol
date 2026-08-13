// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @dev Minimal EIP-20 surface, as in the base escrow.
interface IERC20 {
    function transfer(address to, uint256 value) external returns (bool);
    function transferFrom(address from, address to, uint256 value) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
}

/// @dev ERC-792 arbitrator surface, the part this contract calls. Source:
///      https://github.com/kleros/erc-792 . The arbitrator is chosen by the payer at open time,
///      so any ERC-792 arbitrator works: a Kleros court, a multisig adapter, or a UMA-backed one.
interface IArbitrator {
    function arbitrationCost(bytes calldata extraData) external view returns (uint256 cost);
    function createDispute(uint256 choices, bytes calldata extraData)
        external
        payable
        returns (uint256 disputeID);
}

/// @dev ERC-792 arbitrable surface. The arbitrator calls `rule` back to enforce a decision.
interface IArbitrable {
    event Ruling(IArbitrator indexed arbitrator, uint256 indexed disputeID, uint256 ruling);

    function rule(uint256 disputeID, uint256 ruling) external;
}

/// @dev ERC-3643-shaped compliance gate, reduced to the one check an escrow needs. A real
///      deployment points this at an identity-registry-backed compliance contract; address zero
///      means no gate. Source: ERC-3643 (https://eips.ethereum.org/EIPS/eip-3643).
interface ICompliance {
    function canTransfer(address from, address to, uint256 amount) external view returns (bool);
}

/// @title ArbitratedEscrow
/// @author CASC Escrow, iteration 2 (institutional variant)
/// @notice A milestone escrow with neutral dispute resolution. A payer deposits a total split
///         into milestones and releases them to the payee as work is delivered. Either party may
///         open a dispute, which an ERC-792 arbitrator resolves over the unreleased remainder. A
///         review deadline lets the payee claim the remainder if the payer goes silent, and a
///         dispute deadline refunds the payer if the arbitrator goes silent, so no path locks
///         funds forever. An optional ERC-3643-style compliance gate restricts who may take part.
/// @dev This is the institutional counterpart of the two-party swap (`../escrow/`) and the simple
///      deposit-release escrow (`../deposit-escrow/`). It reuses the base escrow's safety rules
///      verbatim: the observed-delta deposit rule (SPEC.md 5.2), Checks-Effects-Interactions
///      ordering (7), and the OpenZeppelin v5.0.0 SafeERC20-matching bubbling wrapper (5.1). The
///      arbitration surface follows ERC-792 and the compliance surface follows ERC-3643, so the
///      contract integrates the standards rather than any one provider. See SPEC.md.
///
///      Storage packing is deliberately not optimized here. Unlike the base escrow, this variant
///      carries no gas-comparison deliverable, so clarity is preferred over slot packing.
contract ArbitratedEscrow is IArbitrable {
    /// @notice Agreement lifecycle. Resolved is absorbing and means no funds are held.
    /// @dev Active covers a partially released agreement: funds are still held and milestones may
    ///      remain. Disputed freezes releases and timeouts until the arbitrator rules.
    enum Status {
        None,
        Active,
        Disputed,
        Resolved
    }

    /// @notice ERC-792 ruling convention for a two-choice dispute: 0 refuse to arbitrate
    ///         (remainder returns to the payer), 1 pay the payee, 2 refund the payer. Only the
    ///         payee value and the choice count are referenced in code; the rest is the convention.
    uint256 private constant RULING_PAYEE = 1;
    uint256 private constant RULING_CHOICES = 2;

    /// @notice How long after a dispute is raised the payer may reclaim the remainder if the
    ///         arbitrator has not ruled. The no-permanent-lock backstop against a dead arbitrator.
    uint64 public constant DISPUTE_TIMEOUT = 30 days;

    struct Agreement {
        address payer;
        Status status;
        address payee;
        address token;
        address arbitrator;
        address compliance; // address(0) = no gate
        uint128 total; // observed total deposited
        uint128 released; // running amount paid to the payee
        uint64 deadline; // review deadline; past it the remainder is claimable for the payee
        uint64 disputeDeadline; // set when a dispute is raised
        uint256 disputeID; // arbitrator's dispute id, valid while Disputed
        uint256 releasedCount; // milestones released so far
        uint128[] milestones; // milestone amounts, sum == total
    }

    /// @notice Parameters for `open`, grouped to keep the signature readable.
    struct OpenParams {
        address payee;
        address token;
        address arbitrator;
        address compliance; // address(0) for no compliance gate
        uint128[] milestones; // amounts per milestone, each > 0
        uint64 deadline; // must be in the future
    }

    event AgreementOpened(
        uint256 indexed id,
        address indexed payer,
        address indexed payee,
        address token,
        address arbitrator,
        uint128 total,
        uint64 deadline
    );
    event MilestoneReleased(uint256 indexed id, uint256 indexed index, uint128 amount);
    event AgreementResolved(uint256 indexed id, address indexed to, uint128 remainder);
    event DisputeRaised(uint256 indexed id, uint256 indexed disputeID, address indexed by);

    error NotFunded(uint256 id);
    error NotActive(uint256 id);
    error NotDisputed(uint256 id);
    error NotPayer(uint256 id, address caller);
    error NotParty(uint256 id, address caller);
    error NotArbitrator(uint256 id, address caller);
    error NoMilestones();
    error ZeroAmount();
    error ZeroAddress();
    error DeadlineNotInFuture();
    error BeforeDeadline(uint256 id);
    error NotCompliant(address payer, address payee);
    error InvalidRuling(uint256 ruling);
    error AmountOverflow();
    error TransferFailed(address token);

    mapping(uint256 => Agreement) private agreements;
    mapping(uint256 => uint256) private disputeToAgreement; // arbitrator disputeID => agreement id
    uint256 private nextId;

    // =====================================================================
    // Open
    // =====================================================================

    /// @notice Open a milestone escrow. The payer deposits the sum of `milestones` for `payee`,
    ///         releasable in order, disputable through `arbitrator`, claimable for the payee after
    ///         `deadline`.
    /// @dev Records the observed balance delta, not the requested sum (SPEC.md 5.2), so a
    ///      fee-on-transfer token cannot make the escrow claim more than arrived. The stored
    ///      milestone amounts are scaled to the observed total if the token took a fee, so their
    ///      sum always equals what is actually held.
    function open(OpenParams calldata p) external returns (uint256 id) {
        uint256 n = p.milestones.length;
        if (n == 0) revert NoMilestones();
        if (p.payee == address(0) || p.token == address(0) || p.arbitrator == address(0)) {
            revert ZeroAddress();
        }
        if (p.deadline <= block.timestamp) revert DeadlineNotInFuture();

        uint256 requested = 0;
        for (uint256 i = 0; i < n; i++) {
            if (p.milestones[i] == 0) revert ZeroAmount();
            requested += p.milestones[i]; // uint128 values, n bounded by calldata; no overflow
        }
        if (requested > type(uint128).max) revert AmountOverflow();

        if (p.compliance != address(0)) {
            if (!ICompliance(p.compliance).canTransfer(msg.sender, p.payee, requested)) {
                revert NotCompliant(msg.sender, p.payee);
            }
        }

        uint256 balanceBefore = IERC20(p.token).balanceOf(address(this));
        _safeTransferFrom(p.token, msg.sender, address(this), requested);
        uint256 delta = IERC20(p.token).balanceOf(address(this)) - balanceBefore;
        if (delta == 0) revert ZeroAmount();
        if (delta > type(uint128).max) revert AmountOverflow();

        unchecked {
            id = ++nextId;
        }

        Agreement storage a = agreements[id];
        a.payer = msg.sender;
        a.status = Status.Active;
        a.payee = p.payee;
        a.token = p.token;
        a.arbitrator = p.arbitrator;
        a.compliance = p.compliance;
        a.deadline = p.deadline;

        // Store milestones scaled to the observed delta so their sum equals what is held. With a
        // standard token delta == requested and the amounts are unchanged; with a fee token they
        // are scaled down proportionally and any rounding dust is folded into the last milestone.
        // forge-lint: disable-next-line(unsafe-typecast)
        uint128 observed = uint128(delta);
        a.total = observed;
        uint128 running = 0;
        for (uint256 i = 0; i < n; i++) {
            uint128 scaled;
            if (i + 1 == n) {
                scaled = observed - running; // last milestone absorbs the rounding remainder
            } else {
                // In range: milestones[i] < requested, so the quotient is below delta <= uint128.
                // forge-lint: disable-next-line(unsafe-typecast)
                scaled = uint128((uint256(p.milestones[i]) * delta) / requested);
                running += scaled;
            }
            a.milestones.push(scaled);
        }

        emit AgreementOpened(id, msg.sender, p.payee, p.token, p.arbitrator, observed, p.deadline);
    }

    // =====================================================================
    // Release (payer, staged)
    // =====================================================================

    /// @notice Release the next milestone to the payee. Payer only, while Active.
    /// @dev CEI: the released counter and total are updated before the transfer, so a re-entering
    ///      token cannot double-release, and in any case a re-entry from the token fails the payer
    ///      check. When the last milestone is released the agreement becomes Resolved.
    function releaseNext(uint256 id) external {
        Agreement storage a = agreements[id];
        if (a.status == Status.None) revert NotFunded(id);
        if (a.status != Status.Active) revert NotActive(id);
        if (msg.sender != a.payer) revert NotPayer(id, msg.sender);
        // While Active, releasedCount is always below the milestone count: the last release sets
        // Resolved, so there is always a milestone left to release here.
        uint256 index = a.releasedCount;

        uint128 amount = a.milestones[index];
        a.releasedCount = index + 1;
        a.released += amount;
        bool last = a.releasedCount == a.milestones.length;
        if (last) a.status = Status.Resolved;

        emit MilestoneReleased(id, index, amount);
        if (last) emit AgreementResolved(id, a.payee, 0);

        _safeTransfer(a.token, a.payee, amount);
    }

    // =====================================================================
    // Timeout claim (payee-favoring), while Active
    // =====================================================================

    /// @notice Claim the unreleased remainder for the payee once the review deadline has passed.
    ///         Callable by anyone; the remainder always goes to the payee.
    /// @dev The payee-favoring timeout and the liveness backstop against a silent payer. A dispute
    ///      raised before the remainder is claimed diverts to arbitration instead; see `dispute`.
    function claimRemainder(uint256 id) external {
        Agreement storage a = agreements[id];
        if (a.status == Status.None) revert NotFunded(id);
        if (a.status != Status.Active) revert NotActive(id);
        if (block.timestamp < a.deadline) revert BeforeDeadline(id);

        uint128 remainder = a.total - a.released;
        a.released = a.total;
        a.status = Status.Resolved;

        emit AgreementResolved(id, a.payee, remainder);
        _safeTransfer(a.token, a.payee, remainder);
    }

    // =====================================================================
    // Dispute (ERC-792)
    // =====================================================================

    /// @notice Raise a dispute over the unreleased remainder. Either party, while Active. Forwards
    ///         `msg.value` to the arbitrator as the arbitration fee.
    /// @dev Effects (status Disputed, dispute deadline) are set before the external arbitrator
    ///      call, and the returned dispute id is recorded after. A re-entering arbitrator finds the
    ///      agreement already Disputed.
    function dispute(uint256 id) external payable {
        Agreement storage a = agreements[id];
        if (a.status == Status.None) revert NotFunded(id);
        if (a.status != Status.Active) revert NotActive(id);
        if (msg.sender != a.payer && msg.sender != a.payee) revert NotParty(id, msg.sender);

        a.status = Status.Disputed;
        a.disputeDeadline = uint64(block.timestamp) + DISPUTE_TIMEOUT;

        uint256 disputeID =
            IArbitrator(a.arbitrator).createDispute{value: msg.value}(RULING_CHOICES, "");
        a.disputeID = disputeID;
        disputeToAgreement[disputeID] = id;

        emit DisputeRaised(id, disputeID, msg.sender);
    }

    /// @notice ERC-792 callback. The arbitrator enforces its decision over the remainder.
    /// @dev Ruling 1 pays the payee, 2 refunds the payer, 0 (refuse) refunds the payer. Only the
    ///      agreement's arbitrator may call, and only while Disputed.
    function rule(uint256 disputeID, uint256 ruling) external override {
        uint256 id = disputeToAgreement[disputeID];
        Agreement storage a = agreements[id];
        if (a.status != Status.Disputed || a.disputeID != disputeID) revert NotDisputed(id);
        if (msg.sender != a.arbitrator) revert NotArbitrator(id, msg.sender);
        if (ruling > RULING_CHOICES) revert InvalidRuling(ruling);

        address recipient = ruling == RULING_PAYEE ? a.payee : a.payer;
        uint128 remainder = a.total - a.released;
        a.released = a.total;
        a.status = Status.Resolved;

        emit Ruling(IArbitrator(a.arbitrator), disputeID, ruling);
        emit AgreementResolved(id, recipient, remainder);
        _safeTransfer(a.token, recipient, remainder);
    }

    /// @notice Reclaim the remainder to the payer if a dispute is not ruled within DISPUTE_TIMEOUT.
    ///         Callable by anyone; the remainder always goes to the payer.
    /// @dev The no-permanent-lock backstop against a silent or dead arbitrator. Funds return to
    ///      the depositor, the conservative default when no decision was reached.
    function timeoutDispute(uint256 id) external {
        Agreement storage a = agreements[id];
        if (a.status != Status.Disputed) revert NotDisputed(id);
        if (block.timestamp < a.disputeDeadline) revert BeforeDeadline(id);

        uint128 remainder = a.total - a.released;
        a.released = a.total;
        a.status = Status.Resolved;

        emit AgreementResolved(id, a.payer, remainder);
        _safeTransfer(a.token, a.payer, remainder);
    }

    // =====================================================================
    // Views
    // =====================================================================

    function getAgreement(uint256 id) external view returns (Agreement memory) {
        return agreements[id];
    }

    function milestoneCount(uint256 id) external view returns (uint256) {
        return agreements[id].milestones.length;
    }

    // =====================================================================
    // Token wrapper, identical to the base escrow (SPEC.md 5.1).
    // =====================================================================

    function _safeTransfer(address token, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IERC20.transfer.selector, to, value));
        _checkResult(ok, ret, token);
    }

    function _safeTransferFrom(address token, address from, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IERC20.transferFrom.selector, from, to, value));
        _checkResult(ok, ret, token);
    }

    function _checkResult(bool ok, bytes memory ret, address token) private pure {
        if (!ok) {
            assembly {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        if (ret.length != 0 && !abi.decode(ret, (bool))) revert TransferFailed(token);
    }
}
