// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.31;

contract FightPay {
    enum AgreementStatus {
        Pending,
        Win,
        Loss,
        Draw,
        Cancelled
    }

    struct PayoutRule {
        uint256 fixedAmount;
        uint8 percentage;
    }

    struct Recipient {
        string name;
        address walletAddress;
        PayoutRule winPayout;
        PayoutRule lossPayout;
        PayoutRule drawPayout;
    }

    struct Agreement {
        string boxerAname;
        string boxerBname;
        address contractCreator;
        uint256 purseAmount;
        Recipient[] recipients;
        AgreementStatus status;
    }
    uint256 private lastAgreementId;

    mapping(uint256 => Agreement) private agreements;
    mapping(uint256 => mapping(address => bool)) private hasWithdrawn;

    function createAndFund(
        string calldata boxerAname,
        string calldata boxerBname,
        uint256 purseAmount,
        Recipient[] calldata recipients
    ) external payable returns (uint256 agreementId) {
        require(msg.value == purseAmount, "Payment must match the purse");
        require(
            recipients.length >= 1 && recipients.length <= 5,
            "Choose 1 to 5 recipients"
        );
        for (uint256 i = 0; i < recipients.length; i++) {
            address wallet = recipients[i].walletAddress;
            require(wallet != address(0), "Recipient wallet cannot be zero");

            for (uint256 j = 0; j < i; j++) {
                require(
                    wallet != recipients[j].walletAddress,
                    "Duplicate recipient wallet"
                );
            }
        }
        _validateOutcomePayouts(recipients, purseAmount, AgreementStatus.Win);
        _validateOutcomePayouts(recipients, purseAmount, AgreementStatus.Loss);
        _validateOutcomePayouts(recipients, purseAmount, AgreementStatus.Draw);
        lastAgreementId += 1;
        agreementId = lastAgreementId;

        Agreement storage agreement = agreements[agreementId];
        agreement.boxerAname = boxerAname;
        agreement.boxerBname = boxerBname;
        agreement.contractCreator = msg.sender;
        agreement.purseAmount = purseAmount;
        agreement.status = AgreementStatus.Pending;

        for (uint256 i = 0; i < recipients.length; i++) {
            agreement.recipients.push(recipients[i]);
        }

        return agreementId;
    }

    function _validateOutcomePayouts(
        Recipient[] calldata recipients,
        uint256 purseAmount,
        AgreementStatus outcome
    ) private pure {
        uint256 remainingPurse = purseAmount;
        uint256 totalPercentage;

        for (uint256 i = 0; i < recipients.length; i++) {
            PayoutRule calldata rule = recipients[i].drawPayout;

            if (outcome == AgreementStatus.Win) {
                rule = recipients[i].winPayout;
            } else if (outcome == AgreementStatus.Loss) {
                rule = recipients[i].lossPayout;
            }

            require(
                rule.fixedAmount <= remainingPurse,
                "Fixed payouts exceed purse"
            );
            remainingPurse -= rule.fixedAmount;
            totalPercentage += rule.percentage;
        }

        require(totalPercentage <= 100, "Payout percentages exceed 100");
    }
}
