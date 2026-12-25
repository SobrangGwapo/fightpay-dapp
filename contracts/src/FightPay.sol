// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.31;

contract FightPay {
    event AgreementCreated(uint256 indexed agreementId);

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
    address private immutable oracle;

    mapping(uint256 => Agreement) private agreements;
    mapping(uint256 => mapping(address => bool)) private hasWithdrawn;

    constructor(address oracleAddress) {
        require(oracleAddress != address(0), "Oracle address cannot be zero");
        oracle = oracleAddress;
    }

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

        emit AgreementCreated(agreementId);
        return agreementId;
    }

    function getAgreement(
        uint256 agreementId
    ) external view returns (Agreement memory) {
        return _getExistingAgreement(agreementId);
    }

    function reportResult(uint256 agreementId, AgreementStatus result) external {
        require(msg.sender == oracle, "Only the oracle can report results");

        Agreement storage agreement = _getExistingAgreement(agreementId);
        require(agreement.status == AgreementStatus.Pending, "Result already reported");
        require(result != AgreementStatus.Pending, "Result must be final");

        agreement.status = result;
    }

    function getWithdrawalInfo(
        uint256 agreementId,
        address wallet
    ) external view returns (uint256 availableAmount, bool withdrawn) {
        Agreement storage agreement = _getExistingAgreement(agreementId);
        withdrawn = hasWithdrawn[agreementId][wallet];
        availableAmount = withdrawn ? 0 : _entitlement(agreement, wallet);
    }

    function withdraw(uint256 agreementId) external {
        Agreement storage agreement = _getExistingAgreement(agreementId);
        require(agreement.status != AgreementStatus.Pending, "Agreement is still pending");
        require(!hasWithdrawn[agreementId][msg.sender], "Already withdrawn");

        uint256 amount = _entitlement(agreement, msg.sender);
        require(amount > 0, "Nothing to withdraw");

        hasWithdrawn[agreementId][msg.sender] = true;
        (bool success, ) = payable(msg.sender).call{value: amount}("");
        require(success, "ETH transfer failed");
    }

    function _getExistingAgreement(
        uint256 agreementId
    ) private view returns (Agreement storage) {
        require(
            agreementId > 0 && agreementId <= lastAgreementId,
            "Agreement does not exist"
        );
        return agreements[agreementId];
    }

    function _entitlement(
        Agreement storage agreement,
        address wallet
    ) private view returns (uint256 amount) {
        AgreementStatus outcome = agreement.status;
        if (outcome == AgreementStatus.Pending) {
            return 0;
        }
        if (outcome == AgreementStatus.Cancelled) {
            return wallet == agreement.contractCreator ? agreement.purseAmount : 0;
        }

        Recipient[] storage recipients = agreement.recipients;
        uint256 remainingPurse = agreement.purseAmount;
        for (uint256 i = 0; i < recipients.length; i++) {
            remainingPurse -= _payoutRule(recipients[i], outcome).fixedAmount;
        }

        uint256 allocatedAmount;
        for (uint256 i = 0; i < recipients.length; i++) {
            Recipient storage recipient = recipients[i];
            PayoutRule storage rule = _payoutRule(recipient, outcome);
            uint256 payout = rule.fixedAmount + _percentageOf(remainingPurse, rule.percentage);

            allocatedAmount += payout;
            if (recipient.walletAddress == wallet) {
                amount = payout;
            }
        }

        if (wallet == agreement.contractCreator) {
            amount += agreement.purseAmount - allocatedAmount;
        }
    }

    function _payoutRule(
        Recipient storage recipient,
        AgreementStatus outcome
    ) private view returns (PayoutRule storage) {
        if (outcome == AgreementStatus.Win) {
            return recipient.winPayout;
        }
        if (outcome == AgreementStatus.Loss) {
            return recipient.lossPayout;
        }
        return recipient.drawPayout;
    }

    function _percentageOf(uint256 amount, uint256 percentage) private pure returns (uint256) {
        uint256 hundreds = amount / 100;
        uint256 remainder = amount % 100;
        return hundreds * percentage + (remainder * percentage) / 100;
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
