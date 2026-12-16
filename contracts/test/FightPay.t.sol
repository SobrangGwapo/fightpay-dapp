// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.31;

import {FightPay} from "src/FightPay.sol";

interface FightPayTestVm {
    function deal(address account, uint256 balance) external;

    function expectRevert(bytes calldata revertData) external;

    function prank(address sender) external;
}

contract WithdrawalReceiver {
    bool private acceptsPayment;

    receive() external payable {
        require(acceptsPayment);
    }

    function allowPayments() external {
        acceptsPayment = true;
    }

    function withdrawFrom(FightPay fightPay, uint256 agreementId) external {
        fightPay.withdraw(agreementId);
    }
}

contract FightPayTest {
    FightPayTestVm private constant vm = FightPayTestVm(
        address(uint160(uint256(keccak256("hevm cheat code"))))
    );
    address private constant ORACLE = address(0xA11CE);
    address private constant RECIPIENT = address(0xBEEF);
    address private constant SECOND_RECIPIENT = address(0xCAFE);
    uint256 private constant PURSE = 1 ether;

    FightPay private fightPay;

    receive() external payable {}

    function setUp() public {
        fightPay = new FightPay(ORACLE);
    }

    function test_CanDeployFightPay() public view {
        assert(address(fightPay).code.length > 0);
    }

    function test_CanCreateAndFundAgreement() public {
        FightPay.Recipient[] memory recipients = _validRecipients();
        uint256 agreementId = _createAgreement(recipients);

        assert(agreementId == 1);
        assert(address(fightPay).balance == PURSE);

        FightPay.Agreement memory saved = fightPay.getAgreement(agreementId);
        FightPay.Agreement memory expected = FightPay.Agreement({
            boxerAname: "Boxer A",
            boxerBname: "Boxer B",
            contractCreator: address(this),
            purseAmount: PURSE,
            recipients: recipients,
            status: FightPay.AgreementStatus.Pending
        });

        assert(keccak256(abi.encode(saved)) == keccak256(abi.encode(expected)));
    }

    function test_InvalidConfigurationsRevert() public {
        FightPay.Recipient[] memory recipients = _validRecipients();

        _expectRevert("Payment must match the purse");
        fightPay.createAndFund{value: 0.5 ether}("Boxer A", "Boxer B", PURSE, recipients);

        recipients[0].drawPayout.percentage = 101;
        _expectRevert("Payout percentages exceed 100");
        _createAgreement(recipients);

        assert(address(fightPay).balance == 0);
    }

    function test_FixedPayoutAbovePurseReverts() public {
        FightPay.Recipient[] memory recipients = _validRecipients();
        recipients[0].lossPayout.fixedAmount = PURSE + 1;

        _expectRevert("Fixed payouts exceed purse");
        _createAgreement(recipients);
    }

    function test_InvalidRecipientCountsRevert() public {
        _expectRevert("Choose 1 to 5 recipients");
        _createAgreement(new FightPay.Recipient[](0));

        _expectRevert("Choose 1 to 5 recipients");
        _createAgreement(new FightPay.Recipient[](6));
    }

    function test_ZeroRecipientAddressReverts() public {
        FightPay.Recipient[] memory recipients = _validRecipients();
        recipients[0].walletAddress = address(0);

        _expectRevert("Recipient wallet cannot be zero");
        _createAgreement(recipients);
    }

    function test_DuplicateRecipientAddressesRevert() public {
        FightPay.Recipient[] memory recipients = new FightPay.Recipient[](2);
        recipients[0] = _validRecipients()[0];
        recipients[1] = recipients[0];

        _expectRevert("Duplicate recipient wallet");
        _createAgreement(recipients);
    }

    function test_OracleCanReportEachFinalResult() public {
        FightPay.Recipient[] memory recipients = _validRecipients();
        uint256 unreportedId = _createAgreement(recipients);
        FightPay.AgreementStatus[4] memory results = [
            FightPay.AgreementStatus.Win,
            FightPay.AgreementStatus.Loss,
            FightPay.AgreementStatus.Draw,
            FightPay.AgreementStatus.Cancelled
        ];

        for (uint256 i = 0; i < results.length; i++) {
            uint256 agreementId = _createAgreement(recipients);
            vm.prank(ORACLE);
            fightPay.reportResult(agreementId, results[i]);

            assert(fightPay.getAgreement(agreementId).status == results[i]);
        }

        assert(fightPay.getAgreement(unreportedId).status == FightPay.AgreementStatus.Pending);
    }

    function test_UnauthorizedResultReportingReverts() public {
        uint256 agreementId = _createAgreement(_validRecipients());

        _expectRevert("Only the oracle can report results");
        vm.prank(address(0xBAD));
        fightPay.reportResult(agreementId, FightPay.AgreementStatus.Win);

        assert(fightPay.getAgreement(agreementId).status == FightPay.AgreementStatus.Pending);
    }

    function test_RepeatedResultReportingReverts() public {
        uint256 agreementId = _createAgreement(_validRecipients());
        vm.prank(ORACLE);
        fightPay.reportResult(agreementId, FightPay.AgreementStatus.Win);

        _expectRevert("Result already reported");
        vm.prank(ORACLE);
        fightPay.reportResult(agreementId, FightPay.AgreementStatus.Win);

        _expectRevert("Result already reported");
        vm.prank(ORACLE);
        fightPay.reportResult(agreementId, FightPay.AgreementStatus.Cancelled);

        assert(fightPay.getAgreement(agreementId).status == FightPay.AgreementStatus.Win);
    }

    function test_OracleCannotReportPendingAsResult() public {
        uint256 agreementId = _createAgreement(_validRecipients());

        _expectRevert("Result must be final");
        vm.prank(ORACLE);
        fightPay.reportResult(agreementId, FightPay.AgreementStatus.Pending);
    }

    function test_OracleCannotReportUnknownAgreement() public {
        _expectRevert("Agreement does not exist");
        vm.prank(ORACLE);
        fightPay.reportResult(1, FightPay.AgreementStatus.Win);
    }

    function test_WinPaysFixedAmountAndCreatorRemainder() public {
        FightPay.Recipient[] memory recipients = _validRecipients();
        recipients[0].winPayout = FightPay.PayoutRule(0.25 ether, 0);
        uint256 agreementId = _createAgreement(recipients);
        _reportResult(agreementId, FightPay.AgreementStatus.Win);

        _assertWithdrawalInfo(agreementId, RECIPIENT, 0.25 ether, false);
        _assertWithdrawalInfo(agreementId, address(this), 0.75 ether, false);
        _withdrawAndCheck(agreementId, RECIPIENT, 0.25 ether);
        _withdrawAndCheck(agreementId, address(this), 0.75 ether);

        assert(address(fightPay).balance == 0);
    }

    function test_LossPaysPercentagesFromPurse() public {
        FightPay.Recipient[] memory recipients = new FightPay.Recipient[](2);
        recipients[0].name = "Coach";
        recipients[0].walletAddress = RECIPIENT;
        recipients[0].lossPayout.percentage = 40;
        recipients[1].name = "Promoter";
        recipients[1].walletAddress = SECOND_RECIPIENT;
        recipients[1].lossPayout.percentage = 50;
        uint256 agreementId = _createAgreement(recipients);
        _reportResult(agreementId, FightPay.AgreementStatus.Loss);

        _withdrawAndCheck(agreementId, RECIPIENT, 0.4 ether);
        _withdrawAndCheck(agreementId, SECOND_RECIPIENT, 0.5 ether);
        _withdrawAndCheck(agreementId, address(this), 0.1 ether);

        assert(address(fightPay).balance == 0);
    }

    function test_DrawDeductsFixedPayoutsAndGivesRoundingRemainderToCreator() public {
        FightPay.Recipient[] memory recipients = new FightPay.Recipient[](2);
        recipients[0].name = "Creator";
        recipients[0].walletAddress = address(this);
        recipients[0].drawPayout = FightPay.PayoutRule(20, 50);
        recipients[1].name = "Coach";
        recipients[1].walletAddress = RECIPIENT;
        recipients[1].drawPayout = FightPay.PayoutRule(10, 25);
        uint256 agreementId = _createAgreement(recipients, 101);
        _reportResult(agreementId, FightPay.AgreementStatus.Draw);

        _assertWithdrawalInfo(agreementId, address(this), 74, false);
        _assertWithdrawalInfo(agreementId, RECIPIENT, 27, false);
        _withdrawAndCheck(agreementId, address(this), 74);
        _withdrawAndCheck(agreementId, RECIPIENT, 27);

        assert(address(fightPay).balance == 0);
    }

    function test_OnlyCreatorCanWithdrawFullPurseAfterCancellation() public {
        uint256 agreementId = _createAgreement(_validRecipients());
        _reportResult(agreementId, FightPay.AgreementStatus.Cancelled);

        _assertWithdrawalInfo(agreementId, RECIPIENT, 0, false);
        _assertWithdrawalInfo(agreementId, address(this), PURSE, false);
        _expectRevert("Nothing to withdraw");
        vm.prank(RECIPIENT);
        fightPay.withdraw(agreementId);

        _withdrawAndCheck(agreementId, address(this), PURSE);
        _assertWithdrawalInfo(agreementId, address(this), 0, true);

        _expectRevert("Already withdrawn");
        fightPay.withdraw(agreementId);
        assert(address(fightPay).balance == 0);
    }

    function test_PendingAgreementCannotBeWithdrawn() public {
        uint256 agreementId = _createAgreement(_validRecipients());

        _assertWithdrawalInfo(agreementId, RECIPIENT, 0, false);
        _expectRevert("Agreement is still pending");
        vm.prank(RECIPIENT);
        fightPay.withdraw(agreementId);

        assert(address(fightPay).balance == PURSE);
    }

    function test_WalletWithoutEntitlementCannotWithdraw() public {
        uint256 agreementId = _createAgreement(_validRecipients());
        _reportResult(agreementId, FightPay.AgreementStatus.Win);

        _expectRevert("Nothing to withdraw");
        vm.prank(SECOND_RECIPIENT);
        fightPay.withdraw(agreementId);

        assert(address(fightPay).balance == PURSE);
    }

    function test_RecipientCannotWithdrawTwice() public {
        uint256 agreementId = _createAgreement(_validRecipients());
        _reportResult(agreementId, FightPay.AgreementStatus.Win);
        _withdrawAndCheck(agreementId, RECIPIENT, PURSE);

        _assertWithdrawalInfo(agreementId, RECIPIENT, 0, true);
        _expectRevert("Already withdrawn");
        vm.prank(RECIPIENT);
        fightPay.withdraw(agreementId);
    }

    function test_FailedTransferKeepsFundsAndAllowsRetry() public {
        WithdrawalReceiver receiver = new WithdrawalReceiver();
        FightPay.Recipient[] memory recipients = _validRecipients();
        recipients[0].walletAddress = address(receiver);
        uint256 agreementId = _createAgreement(recipients);
        _reportResult(agreementId, FightPay.AgreementStatus.Win);

        _expectRevert("ETH transfer failed");
        receiver.withdrawFrom(fightPay, agreementId);

        _assertWithdrawalInfo(agreementId, address(receiver), PURSE, false);
        assert(address(receiver).balance == 0);
        assert(address(fightPay).balance == PURSE);

        receiver.allowPayments();
        receiver.withdrawFrom(fightPay, agreementId);

        _assertWithdrawalInfo(agreementId, address(receiver), 0, true);
        assert(address(receiver).balance == PURSE);
        assert(address(fightPay).balance == 0);
    }

    function test_AgreementsKeepSeparateBalancesAndWithdrawals() public {
        FightPay.Recipient[] memory recipients = _validRecipients();
        uint256 firstId = _createAgreement(recipients);
        uint256 secondId = _createAgreement(recipients, 2 ether);
        _reportResult(firstId, FightPay.AgreementStatus.Win);

        _withdrawAndCheck(firstId, RECIPIENT, PURSE);
        _assertWithdrawalInfo(firstId, RECIPIENT, 0, true);
        _assertWithdrawalInfo(secondId, RECIPIENT, 0, false);
        assert(fightPay.getAgreement(secondId).status == FightPay.AgreementStatus.Pending);
        assert(address(fightPay).balance == 2 ether);

        _reportResult(secondId, FightPay.AgreementStatus.Draw);
        _withdrawAndCheck(secondId, RECIPIENT, 2 ether);

        assert(address(fightPay).balance == 0);
    }

    function test_PercentageCalculationHandlesLargePurse() public {
        uint256 largePurse = type(uint256).max / 2;
        vm.deal(address(this), largePurse);
        uint256 agreementId = _createAgreement(_validRecipients(), largePurse);
        _reportResult(agreementId, FightPay.AgreementStatus.Win);

        _assertWithdrawalInfo(agreementId, RECIPIENT, largePurse, false);
    }

    function test_WithdrawalInfoRejectsUnknownAgreement() public {
        _expectRevert("Agreement does not exist");
        fightPay.getWithdrawalInfo(1, RECIPIENT);
    }

    function _validRecipients() private pure returns (FightPay.Recipient[] memory recipients) {
        FightPay.PayoutRule memory payout = FightPay.PayoutRule({
            fixedAmount: 0,
            percentage: 100
        });

        recipients = new FightPay.Recipient[](1);
        recipients[0] = FightPay.Recipient({
            name: "Coach",
            walletAddress: RECIPIENT,
            winPayout: payout,
            lossPayout: payout,
            drawPayout: payout
        });
    }

    function _createAgreement(FightPay.Recipient[] memory recipients) private returns (uint256) {
        return _createAgreement(recipients, PURSE);
    }

    function _createAgreement(
        FightPay.Recipient[] memory recipients,
        uint256 purse
    ) private returns (uint256) {
        return fightPay.createAndFund{value: purse}("Boxer A", "Boxer B", purse, recipients);
    }

    function _reportResult(uint256 agreementId, FightPay.AgreementStatus result) private {
        vm.prank(ORACLE);
        fightPay.reportResult(agreementId, result);
    }

    function _assertWithdrawalInfo(
        uint256 agreementId,
        address wallet,
        uint256 expectedAmount,
        bool expectedWithdrawn
    ) private view {
        (uint256 availableAmount, bool withdrawn) = fightPay.getWithdrawalInfo(agreementId, wallet);
        assert(availableAmount == expectedAmount);
        assert(withdrawn == expectedWithdrawn);
    }

    function _withdrawAndCheck(uint256 agreementId, address wallet, uint256 expectedAmount) private {
        uint256 balanceBefore = wallet.balance;
        vm.prank(wallet);
        fightPay.withdraw(agreementId);
        assert(wallet.balance == balanceBefore + expectedAmount);
    }

    function _expectRevert(string memory message) private {
        vm.expectRevert(abi.encodeWithSignature("Error(string)", message));
    }
}
