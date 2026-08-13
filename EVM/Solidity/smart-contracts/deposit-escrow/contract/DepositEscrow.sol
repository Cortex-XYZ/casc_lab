// SPDX-License-Identifier: MIT
pragma solidity 0.8.36;

/// @dev Minimal EIP-20 surface. Used to build calldata for the wrapper and to read balances for
///      the observed-delta rule.
interface IERC20 {
    function transfer(address to, uint256 value) external returns (bool);
    function transferFrom(address from, address to, uint256 value) external returns (bool);
    function balanceOf(address who) external view returns (uint256);
}

/// @title DepositEscrow
/// @author CASC Escrow, iteration 2 (simple variant)
/// @notice One-sided ERC20 deposit-release escrow. A payer deposits tokens for a named payee
///         against a review window. Within the window the payer may release the funds to the
///         payee or refund them to themselves; once the window closes with no refund, anyone may
///         claim the funds for the payee. This is the marketplace / confirm-or-timeout escrow,
///         the one-sided counterpart of the two-party swap in `../escrow/`.
/// @dev No arbiter and no oracle. Without a neutral third party this contract cannot adjudicate
///      whether an off-chain deliverable was met, so the trust model is explicit: the review
///      window favors the payee. If the payer does not refund before the deadline, the payee is
///      entitled to the funds. The payer's protection is the window itself, in which they may
///      reject the deal. Neutral dispute resolution is the job of the institutional variant in
///      `../arbitrated-escrow/`, not this contract. See SPEC.md section 1.
///
///      The safety rules are inherited verbatim from the base escrow (`../escrow/SPEC.md`): the
///      observed-delta rule for fee-on-transfer tokens (5.2), Checks-Effects-Interactions
///      ordering (7), and the OpenZeppelin v5.0.0 SafeERC20-matching bubbling wrapper (5.1).
///      Only the state machine is new.
contract DepositEscrow {
    /// @notice Agreement lifecycle. Released and Refunded are absorbing. SPEC.md 2.
    /// @dev None is 0, so an unopened id reads as None without a separate existence flag.
    enum Status {
        None,
        Funded,
        Released,
        Refunded
    }

    /// @notice One escrow agreement. Field order is the ABI tuple returned by `getAgreement` and
    ///         the storage layout. SPEC.md 4.1.
    /// @dev Four slots:
    ///        slot 0  payer (160) + status (8), 88 free
    ///        slot 1  payee (160), 96 free
    ///        slot 2  token (160), 96 free
    ///        slot 3  amount (128) + deadline (64), 64 free
    ///      `uint128` for amount matches the base escrow and admits every realistic token
    ///      supply; `uint64` for the deadline is a unix seconds timestamp, good past the year
    ///      500 billion. amount is the observed amount, not the requested one (5.2).
    struct Agreement {
        address payer;
        Status status;
        address payee;
        address token;
        uint128 amount;
        uint64 deadline;
    }

    /// @notice SPEC.md 3.1. One event per transition.
    event AgreementOpened(
        uint256 indexed id,
        address indexed payer,
        address indexed payee,
        address token,
        uint128 amount,
        uint64 deadline
    );
    event AgreementReleased(uint256 indexed id, address indexed payee);
    event AgreementRefunded(uint256 indexed id, address indexed payer);
    event AgreementClaimed(uint256 indexed id, address indexed payee);

    /// @notice SPEC.md 3.2.
    error NotFunded(uint256 id);
    error NotPayer(uint256 id, address caller);
    error ZeroAmount();
    error ZeroAddress();
    error DeadlineNotInFuture();
    error BeforeDeadline(uint256 id);
    error AfterDeadline(uint256 id);
    error TransferFailed(address token);
    error AmountOverflow();

    /// @dev SPEC.md 4.2. A mapping, never an array, so cost does not depend on how many
    ///      agreements exist. Monotonic ids; the first issued id is 1, id 0 is the None sentinel.
    mapping(uint256 => Agreement) private agreements;
    uint256 private nextId;

    /// @notice Open an agreement: escrow `amount` of `token` for `payee`, reviewable until
    ///         `deadline`.
    /// @dev Records the observed balance delta rather than the requested amount (SPEC.md 5.2), so
    ///      a fee-on-transfer token cannot make the stored amount exceed what actually arrived.
    /// @param payee Party the funds are held for.
    /// @param token ERC20 escrowed by the payer.
    /// @param amount Amount of `token` to pull from the payer.
    /// @param deadline Unix seconds after which the payer can no longer refund and the funds
    ///        become claimable for the payee. Must be in the future.
    /// @return id The new agreement id.
    function open(address payee, address token, uint128 amount, uint64 deadline)
        external
        returns (uint256 id)
    {
        if (amount == 0) revert ZeroAmount();
        if (payee == address(0) || token == address(0)) revert ZeroAddress();
        if (deadline <= block.timestamp) revert DeadlineNotInFuture();

        uint256 balanceBefore = IERC20(token).balanceOf(address(this));
        _safeTransferFrom(token, msg.sender, address(this), amount);
        uint256 delta = IERC20(token).balanceOf(address(this)) - balanceBefore;
        if (delta == 0) revert ZeroAmount();
        // SPEC.md 5.2. Checked explicitly so the cast below is provably exact, mirroring the base
        // escrow's A12 amendment.
        if (delta > type(uint128).max) revert AmountOverflow();

        // forge-lint: disable-next-line(unsafe-typecast)
        uint128 observed = uint128(delta);

        // Cannot realistically overflow: one increment per open.
        unchecked {
            id = ++nextId;
        }

        agreements[id] = Agreement({
            payer: msg.sender,
            status: Status.Funded,
            payee: payee,
            token: token,
            amount: observed,
            deadline: deadline
        });

        emit AgreementOpened(id, msg.sender, payee, token, observed, deadline);
    }

    /// @notice Release the escrowed funds to the payee. Payer only, at any time while Funded.
    /// @dev The payer confirming the deal. Status is written before the transfer (CEI), so a
    ///      token that re-enters hits the status check and reverts `NotFunded`.
    function release(uint256 id) external {
        Agreement memory a = agreements[id];
        if (a.status != Status.Funded) revert NotFunded(id);
        if (msg.sender != a.payer) revert NotPayer(id, msg.sender);

        agreements[id].status = Status.Released;
        emit AgreementReleased(id, a.payee);

        _safeTransfer(a.token, a.payee, a.amount);
    }

    /// @notice Refund the escrowed funds to the payer. Payer only, and only before the deadline.
    /// @dev The payer rejecting the deal within the review window. After the deadline this path
    ///      is closed and the funds belong to the payee via `claim`, which is what makes the
    ///      deadline a guarantee to the payee rather than a suggestion.
    function refund(uint256 id) external {
        Agreement memory a = agreements[id];
        if (a.status != Status.Funded) revert NotFunded(id);
        if (msg.sender != a.payer) revert NotPayer(id, msg.sender);
        if (block.timestamp >= a.deadline) revert AfterDeadline(id);

        agreements[id].status = Status.Refunded;
        emit AgreementRefunded(id, a.payer);

        _safeTransfer(a.token, a.payer, a.amount);
    }

    /// @notice Claim the escrowed funds for the payee once the review window has closed. Callable
    ///         by anyone; the funds always go to the recorded payee.
    /// @dev Permissionless on purpose. The payee always receives the funds regardless of caller,
    ///      so a relayer can settle on the payee's behalf and the agreement can never be stranded
    ///      after its deadline. This is the liveness guarantee: a Funded agreement past its
    ///      deadline is always claimable.
    function claim(uint256 id) external {
        Agreement memory a = agreements[id];
        if (a.status != Status.Funded) revert NotFunded(id);
        if (block.timestamp < a.deadline) revert BeforeDeadline(id);

        agreements[id].status = Status.Released;
        emit AgreementClaimed(id, a.payee);

        _safeTransfer(a.token, a.payee, a.amount);
    }

    /// @notice Read an agreement. An id that was never opened reads as a zeroed agreement with
    ///         status None.
    function getAgreement(uint256 id) external view returns (Agreement memory) {
        return agreements[id];
    }

    /// @dev SafeERC20-style wrapper, matching OpenZeppelin v5.0.0 `SafeERC20._callOptionalReturn`:
    ///      the token reverts, bubble it; returns non-empty data decoding to false, revert
    ///      TransferFailed; returns empty or true, success. One call on every path. Identical to
    ///      the base escrow's wrapper.
    function _safeTransfer(address token, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IERC20.transfer.selector, to, value));
        _checkResult(ok, ret, token);
    }

    /// @dev transferFrom counterpart of `_safeTransfer`. Same rules, one call.
    function _safeTransferFrom(address token, address from, address to, uint256 value) private {
        (bool ok, bytes memory ret) =
            token.call(abi.encodeWithSelector(IERC20.transferFrom.selector, from, to, value));
        _checkResult(ok, ret, token);
    }

    /// @dev Verdict on one token call. The assembly re-throws the returndata of a failed call
    ///      unchanged, the single bubbling exception the base escrow's SPEC.md section 8 permits.
    function _checkResult(bool ok, bytes memory ret, address token) private pure {
        if (!ok) {
            assembly {
                revert(add(ret, 0x20), mload(ret))
            }
        }
        if (ret.length != 0 && !abi.decode(ret, (bool))) revert TransferFailed(token);
    }
}
