// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.31;

import {FightPay} from "src/FightPay.sol";

interface FightPayTestVm {
    function expectRevert(bytes calldata revertData) external;

    function prank(address sender) external;
}

contract FightPayTest {
    FightPayTestVm private constant vm = FightPayTestVm(
        address(uint160(uint256(keccak256("hevm cheat code"))))
    );
    address private constant ORACLE = address(0xA11CE);
    uint256 private constant PURSE = 1 ether;

    FightPay private fightPay;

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

    function _validRecipients() private pure returns (FightPay.Recipient[] memory recipients) {
        FightPay.PayoutRule memory payout = FightPay.PayoutRule({
            fixedAmount: 0,
            percentage: 100
        });

        recipients = new FightPay.Recipient[](1);
        recipients[0] = FightPay.Recipient({
            name: "Coach",
            walletAddress: address(0xBEEF),
            winPayout: payout,
            lossPayout: payout,
            drawPayout: payout
        });
    }

    function _createAgreement(FightPay.Recipient[] memory recipients) private returns (uint256) {
        return fightPay.createAndFund{value: PURSE}("Boxer A", "Boxer B", PURSE, recipients);
    }

    function _expectRevert(string memory message) private {
        vm.expectRevert(abi.encodeWithSignature("Error(string)", message));
    }
}
