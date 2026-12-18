import { getAddress, MaxUint256, parseEther, ZeroAddress } from 'ethers';

export const MAX_RECIPIENTS = 5;

export const OUTCOMES = [
  { key: 'winPayout', label: 'Win' },
  { key: 'lossPayout', label: 'Loss' },
  { key: 'drawPayout', label: 'Draw' },
];

export function newRecipient(id) {
  return {
    id,
    name: '',
    walletAddress: '',
    winPayout: { fixedAmount: '', percentage: '' },
    lossPayout: { fixedAmount: '', percentage: '' },
    drawPayout: { fixedAmount: '', percentage: '' },
  };
}

export function ethereumAddress(value) {
  if (!/^0x[0-9a-f]{40}$/i.test(value)) {
    throw new Error('Enter a wallet address starting with 0x.');
  }
  const address = getAddress(value);
  if (address === ZeroAddress) {
    throw new Error('The zero address cannot be used.');
  }
  return address;
}

export function parseEth(value, label) {
  const amount = value.trim();
  if (!/^(?:[0-9]+(?:\.[0-9]{0,18})?|\.[0-9]{1,18})$/.test(amount)) {
    throw new Error(`${label} must be a non-negative ETH amount with up to 18 decimal places.`);
  }
  const wei = parseEther(amount);
  if (wei > MaxUint256) {
    throw new Error(`${label} is too large.`);
  }
  return wei;
}

export function parseRule(rule, label) {
  const percentage = rule.percentage.trim() || '0';
  if (!/^[0-9]+$/.test(percentage) || Number(percentage) > 100) {
    throw new Error(`${label} percentage must be a whole number from 0 to 100.`);
  }
  return {
    fixedAmount: parseEth(rule.fixedAmount.trim() || '0', `${label} fixed payout`),
    percentage: Number(percentage),
  };
}

export function previewOutcome(purse, rules) {
  const totalFixed = rules.reduce((sum, rule) => sum + rule.fixedAmount, 0n);
  const totalPercentage = rules.reduce((sum, rule) => sum + rule.percentage, 0);
  if (totalFixed > purse) {
    throw new Error('Fixed payouts exceed the purse.');
  }
  if (totalPercentage > 100) {
    throw new Error('Percentages exceed 100% in total.');
  }

  const remaining = purse - totalFixed;
  const shares = rules.map((rule) => rule.fixedAmount + (remaining * BigInt(rule.percentage)) / 100n);
  const creatorRemainder = purse - shares.reduce((sum, share) => sum + share, 0n);
  return { shares, creatorRemainder };
}

export function prepareAgreement(boxerA, boxerB, purse, recipients) {
  const boxerAName = boxerA.trim();
  const boxerBName = boxerB.trim();
  if (!boxerAName || !boxerBName) {
    throw new Error('Enter both boxer names.');
  }

  const purseAmount = parseEth(purse, 'Purse');
  if (purseAmount === 0n) {
    throw new Error('Enter a purse greater than 0 ETH.');
  }

  const seenWallets = new Set();
  const contractRecipients = recipients.map((recipient, index) => {
    const label = `Recipient ${index + 1}`;
    const name = recipient.name.trim();
    if (!name) {
      throw new Error(`Enter a name for ${label.toLowerCase()}.`);
    }

    let walletAddress;
    try {
      walletAddress = ethereumAddress(recipient.walletAddress.trim());
    } catch {
      throw new Error(`${label} must have a valid, non-zero Ethereum wallet address.`);
    }
    if (seenWallets.has(walletAddress)) {
      throw new Error(`${label} uses an address already listed.`);
    }
    seenWallets.add(walletAddress);

    const rules = Object.fromEntries(OUTCOMES.map(({ key, label: outcome }) => [
      key,
      parseRule(recipient[key], `${label} ${outcome.toLowerCase()}`),
    ]));
    return { name, walletAddress, ...rules };
  });

  for (const { key, label } of OUTCOMES) {
    try {
      previewOutcome(purseAmount, contractRecipients.map((recipient) => recipient[key]));
    } catch (error) {
      throw new Error(`${label}: ${error.message}`);
    }
  }

  return { boxerAName, boxerBName, purseAmount, contractRecipients };
}
