import React, { useRef, useState } from 'react';
import { formatEther } from 'ethers';
import {
  MAX_RECIPIENTS, OUTCOMES, newRecipient, parseEth, parseRule, prepareAgreement, previewOutcome,
} from './agreement.js';
import { NETWORKS, createAndFund, useWallet, walletError } from './wallet.js';
import { AgreementLookup } from './AgreementLookup.jsx';

function fundingSuccess(receipt) {
  const event = receipt.logs.find((log) => log.eventName === 'AgreementCreated');
  return event ? `Agreement #${event.args.agreementId} created and funded.` : 'Agreement created and funded.';
}

function renderEth(amount) {
  return `${formatEther(amount).replace(/\.0$/, '')} ETH`;
}

function WalletPanel({ wallet, disabled }) {
  const [working, setWorking] = useState(false);
  const [error, setError] = useState('');

  async function run(action) {
    setWorking(true);
    setError('');
    try {
      await action();
    } catch (failure) {
      setError(walletError(failure, 'Could not update MetaMask. Try again.'));
    } finally {
      setWorking(false);
    }
  }

  return (
    <section className="wallet" aria-label="Wallet connection">
      <div>
        <div className="wallet-state" role="status">
          <span className={wallet.address && wallet.network ? 'dot ready' : 'dot'} />
          {wallet.address ? (wallet.network?.name ?? `Unsupported network (${wallet.chainId ?? 'unknown'})`) : 'Wallet disconnected'}
        </div>
        {wallet.address && <div className="wallet-address">{wallet.address}</div>}
      </div>
      {wallet.address ? (
        <div className="network-buttons" aria-label="Supported networks" role="group">
          {Object.values(NETWORKS).map((network) => (
            <button
              key={network.id}
              type="button"
              className="button secondary network-button"
              aria-pressed={wallet.chainId === network.id}
              disabled={working || disabled || wallet.chainId === network.id}
              onClick={() => run(() => wallet.switchNetwork(network))}
            >
              {network.name}
            </button>
          ))}
        </div>
      ) : wallet.provider ? (
        <button type="button" className="button secondary" disabled={working || disabled} onClick={() => run(wallet.connect)}>
          {working ? 'Connecting…' : 'Connect MetaMask'}
        </button>
      ) : (
        <a className="button secondary" href="https://metamask.io/download/" target="_blank" rel="noreferrer">Install MetaMask</a>
      )}
      {error && <p className="wallet-error" role="alert">{error}</p>}
    </section>
  );
}

function RecipientFields({ recipient, index, removable, onChange, onRemove }) {
  return (
    <fieldset className="recipient">
      <legend>Recipient {index + 1}</legend>
      <div className="recipient-details">
        <label>
          Name
          <input required value={recipient.name} onChange={(event) => onChange({ name: event.target.value })} />
        </label>
        <label>
          Wallet address
          <input
            required
            spellCheck={false}
            autoCapitalize="none"
            value={recipient.walletAddress}
            placeholder="0x…"
            onChange={(event) => onChange({ walletAddress: event.target.value })}
          />
        </label>
      </div>
      <div className="rules">
        {OUTCOMES.map(({ key, label }) => (
          <fieldset key={key} className="rule">
            <legend>{label}</legend>
            <label>
              Fixed (ETH)
              <input
                aria-label={`${label} fixed payout in ETH`}
                inputMode="decimal"
                placeholder="0"
                value={recipient[key].fixedAmount}
                onChange={(event) => onChange({ [key]: { ...recipient[key], fixedAmount: event.target.value } })}
              />
            </label>
            <label>
              Share (%)
              <input
                aria-label={`${label} percentage payout`}
                inputMode="numeric"
                placeholder="0"
                value={recipient[key].percentage}
                onChange={(event) => onChange({ [key]: { ...recipient[key], percentage: event.target.value } })}
              />
            </label>
          </fieldset>
        ))}
      </div>
      {removable && <button className="text-button" type="button" onClick={onRemove}>Remove recipient {index + 1}</button>}
    </fieldset>
  );
}

function PayoutPreview({ purse, recipients }) {
  let amount;
  try {
    amount = parseEth(purse, 'Purse');
  } catch {
    amount = null;
  }
  const previews = amount === null ? [] : OUTCOMES.map(({ key, label }) => {
    try {
      const rules = recipients.map((recipient, index) => parseRule(recipient[key], `Recipient ${index + 1}`));
      return { label, ...previewOutcome(amount, rules) };
    } catch (error) {
      return { label, error: error.message };
    }
  });

  return (
    <section className="card preview" aria-labelledby="preview-title">
      <h2 id="preview-title">Payout preview</h2>
      <p className="hint">Outcomes are from Boxer A’s perspective. Fixed payouts come first, then percentages use the remaining purse.</p>
      {amount === null || amount === 0n ? (
        <p className="empty-preview">Enter a positive purse to preview payouts.</p>
      ) : (
        <div className="preview-outcomes">
          {previews.map(({ label, error, shares, creatorRemainder }) => (
            <div className="outcome-preview" key={label}>
              <h3>{label}</h3>
              {error ? <p className="preview-error">{error}</p> : (
                <dl>
                  {shares.map((share, index) => (
                    <div className="payout-row" key={recipients[index].id}>
                      <dt>{recipients[index].name.trim() || `Recipient ${index + 1}`}</dt>
                      <dd>{renderEth(share)}</dd>
                    </div>
                  ))}
                  <div className="payout-row remainder">
                    <dt>Creator remainder</dt>
                    <dd>{renderEth(creatorRemainder)}</dd>
                  </div>
                </dl>
              )}
            </div>
          ))}
        </div>
      )}
    </section>
  );
}

export function App() {
  const wallet = useWallet();
  const [view, setView] = useState('create');
  const nextId = useRef(2);
  const fundingInProgress = useRef(false);
  const [boxerA, setBoxerA] = useState('');
  const [boxerB, setBoxerB] = useState('');
  const [purse, setPurse] = useState('');
  const [recipients, setRecipients] = useState(() => [newRecipient(1)]);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState(null);

  function addRecipient() {
    const recipient = newRecipient(nextId.current++);
    setRecipients((current) => current.length < MAX_RECIPIENTS ? [...current, recipient] : current);
  }

  function updateRecipient(id, fields) {
    setRecipients((current) => current.map((recipient) => recipient.id === id ? { ...recipient, ...fields } : recipient));
  }

  async function submit(event) {
    event.preventDefault();
    if (fundingInProgress.current) return;
    fundingInProgress.current = true;
    setBusy(true);
    let submitted;

    try {
      const agreement = prepareAgreement(boxerA, boxerB, purse, recipients);
      setNotice({ message: 'Confirm the transaction in MetaMask.' });
      const transaction = await createAndFund(wallet, agreement);
      submitted = { hash: transaction.hash, explorer: wallet.network.explorer };
      setNotice({ ...submitted, message: 'Transaction submitted. Waiting for confirmation…' });
      const receipt = await transaction.wait(1, 120_000);
      setNotice({ ...submitted, hash: receipt.hash, message: fundingSuccess(receipt), kind: 'success' });
    } catch (error) {
      if (error.code === 'TRANSACTION_REPLACED' && !error.cancelled && error.receipt?.status === 1) {
        setNotice({ ...submitted, hash: error.receipt.hash, message: 'Agreement created and funded.', kind: 'success' });
      } else {
        const message = error.code === 'TRANSACTION_REPLACED'
          ? 'The funding transaction was cancelled or replaced in MetaMask.'
          : walletError(error, submitted
            ? 'Could not confirm the transaction. Check it in MetaMask before trying again.'
            : 'Could not submit the transaction. Check your wallet and network.');
        setNotice({ ...submitted, message, kind: 'error' });
      }
    } finally {
      fundingInProgress.current = false;
      setBusy(false);
    }
  }

  const canFund = wallet.address && wallet.network?.contractAddress?.trim();

  return (
    <>
      <header className="topbar">
        <div className="topbar-inner">
          <span className="wordmark">Fight<span>Pay</span></span>
          <WalletPanel wallet={wallet} disabled={busy} />
        </div>
      </header>
      <main className="page">
        <nav className="view-switch" aria-label="Agreements">
          <button type="button" className="button outline" aria-pressed={view === 'create'} onClick={() => setView('create')}>Create agreement</button>
          <button type="button" className="button outline" aria-pressed={view === 'lookup'} onClick={() => setView('lookup')}>Find agreement</button>
        </nav>
        <section hidden={view !== 'lookup'}>
          <AgreementLookup key={wallet.chainId ?? 'offline'} wallet={wallet} />
        </section>
        <section hidden={view !== 'create'}>
        <div className="page-heading">
          <h1>Create agreement</h1>
          <p>Set the match purse and decide how recipients are paid for each result.</p>
        </div>
        <div className="layout">
          <form onSubmit={submit}>
            <fieldset disabled={busy} className="form-fields">
              <section className="card" aria-labelledby="match-title">
                <h2 id="match-title">Match details</h2>
                <div className="names">
                  <label>Boxer A<input required value={boxerA} onChange={(event) => setBoxerA(event.target.value)} /></label>
                  <label>Boxer B<input required value={boxerB} onChange={(event) => setBoxerB(event.target.value)} /></label>
                </div>
                <label className="purse">Purse (test ETH)<input required inputMode="decimal" placeholder="0.00" value={purse} onChange={(event) => setPurse(event.target.value)} /></label>
              </section>
              <section className="card" aria-labelledby="recipient-title">
                <div className="section-heading">
                  <h2 id="recipient-title">Recipients</h2>
                  <span>{recipients.length} of {MAX_RECIPIENTS}</span>
                </div>
                {recipients.map((recipient, index) => (
                  <RecipientFields
                    key={recipient.id}
                    recipient={recipient}
                    index={index}
                    removable={recipients.length > 1}
                    onChange={(fields) => updateRecipient(recipient.id, fields)}
                    onRemove={() => setRecipients((current) => current.filter((entry) => entry.id !== recipient.id))}
                  />
                ))}
                <button type="button" className="button outline" disabled={recipients.length >= MAX_RECIPIENTS} onClick={addRecipient}>+ Add recipient</button>
              </section>
            </fieldset>
            <div className="funding">
              <button type="submit" className="button primary" disabled={!canFund || busy}>{busy ? 'Funding…' : 'Create & Fund'}</button>
              {!wallet.address && <p className="hint">Connect MetaMask to fund the agreement.</p>}
              {wallet.address && !wallet.network && <p className="hint">Switch to Anvil or Sepolia to fund the agreement.</p>}
              {wallet.address && wallet.network && !canFund && (
                <p className="hint">Set <code>{wallet.network.configKey}</code> in <code>.env.local</code> to the deployed FightPay address.</p>
              )}
            </div>
            <div role="status" aria-live="polite">
              {notice && (
                <div className={`notice ${notice.kind ?? ''}`}>
                  <p>{notice.message}</p>
                  {notice.hash && (notice.explorer
                    ? <a href={`${notice.explorer}${notice.hash}`} target="_blank" rel="noreferrer">View transaction on Etherscan</a>
                    : <code>{notice.hash}</code>)}
                </div>
              )}
            </div>
          </form>
          <PayoutPreview purse={purse} recipients={recipients} />
        </div>
        </section>
      </main>
    </>
  );
}
