import React, { useEffect, useRef, useState } from 'react';
import { formatEther, MaxUint256 } from 'ethers';
import { OUTCOMES } from './agreement.js';
import { fightPayContract, walletError } from './wallet.js';

const statuses = ['Pending', 'Win', 'Loss', 'Draw', 'Cancelled'];

function AgreementDetails({ wallet, id }) {
  const { address, provider, network } = wallet;
  const [revision, setRevision] = useState(0);
  const [data, setData] = useState(null);
  const [error, setError] = useState('');
  const [outcome, setOutcome] = useState('');
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState(null);
  const inFlight = useRef(false);

  useEffect(() => {
    let active = true;
    async function read() {
      try {
        const contract = await fightPayContract({ address, provider, network });
        const blockTag = await contract.runner.getBlockNumber();
        const agreement = await contract.getAgreement(id, { blockTag });
        const withdrawal = address ? await contract.getWithdrawalInfo(id, address, { blockTag }) : null;
        if (active) setData({ agreement, withdrawal });
      } catch (failure) {
        if (!active) return;
        const reason = failure.reason || failure.info?.error?.message || '';
        setError(reason.includes('Agreement does not exist')
          ? `Agreement #${id} was not found on ${network.name}.`
          : walletError(failure, 'Could not load this agreement. Check your network and try again.'));
      }
    }
    read();
    return () => { active = false; };
  }, [address, provider, network, id, revision]);

  async function transact(action) {
    if (inFlight.current) return;
    inFlight.current = true;
    setBusy(true);
    setNotice({ message: 'Confirm the transaction in MetaMask.' });
    let hash;
    let confirmed = false;
    try {
      const contract = await fightPayContract(wallet, true);
      const overrides = { chainId: network.id };
      const tx = action === 'report'
        ? await contract.reportResult(id, Number(outcome), overrides)
        : await contract.withdraw(id, overrides);
      hash = tx.hash;
      setNotice({ message: 'Transaction submitted. Waiting for confirmation…', hash });
      const receipt = await tx.wait(1, 120_000);
      hash = receipt.hash;
      confirmed = true;
    } catch (failure) {
      if (failure.code === 'TRANSACTION_REPLACED' && !failure.cancelled && failure.receipt?.status === 1) {
        hash = failure.receipt.hash;
        confirmed = true;
      } else {
        const message = walletError(failure, hash
          ? 'Check the transaction in MetaMask and look up the agreement again before retrying.'
          : 'Transaction could not be submitted. Check your wallet and try again.');
        setNotice({ kind: 'error', message, hash });
      }
    } finally {
      inFlight.current = false;
      setBusy(false);
    }
    if (confirmed) {
      setNotice({ kind: 'success', message: action === 'report' ? 'Result recorded.' : 'Withdrawal confirmed.', hash });
    }
    setData(null);
    setError('');
    setRevision((value) => value + 1);
  }

  const agreement = data?.agreement;
  const withdrawal = data?.withdrawal;
  const status = agreement && statuses[Number(agreement.status)];
  return (
    <>
      {notice && <div role="status" className={`notice ${notice.kind ?? ''}`}>
        <p>{notice.message}</p>
        {notice.hash && (network.explorer
          ? <a href={network.explorer + notice.hash} target="_blank" rel="noreferrer">View transaction on Etherscan</a>
          : <code>{notice.hash}</code>)}
      </div>}
      {error && <p className="notice error" role="alert">{error}</p>}
      {!data && !error && <p role="status">Loading agreement #{id}…</p>}
      {agreement && <div className="layout">
        <section className="card match-details">
          <div className="section-heading"><h2>Agreement #{id}</h2><strong>{status}</strong></div>
          <h3>{agreement.boxerAname} vs {agreement.boxerBname}</h3>
          <p>Purse <strong>{formatEther(agreement.purseAmount)} ETH</strong></p>
          <p>Creator <code>{agreement.contractCreator}</code></p>
          <h3>Recipients</h3>
          {agreement.recipients.map((recipient) => (
            <section key={recipient.walletAddress} className="outcome-preview">
              <h4>{recipient.name}</h4>
              <code>{recipient.walletAddress}</code>
              <table>
                <thead><tr><th>Result</th><th>Fixed (ETH)</th><th>Share (%)</th></tr></thead>
                <tbody>{OUTCOMES.map(({ key, label }) => (
                  <tr key={key}><th scope="row">{label}</th><td>{formatEther(recipient[key].fixedAmount)}</td><td>{recipient[key].percentage.toString()}</td></tr>
                ))}</tbody>
              </table>
            </section>
          ))}
        </section>
        <div className="agreement-actions">
          {status === 'Pending' && <section className="card">
            <h2>Report result</h2>
            <p className="hint">Only the Mock Oracle wallet can report the final result. Win and Loss refer to Boxer A.</p>
            <label>Final result
              <select value={outcome} disabled={busy || !address} onChange={(event) => setOutcome(event.target.value)}>
                <option value="">Select a result</option>
                {statuses.slice(1).map((label, index) => <option key={label} value={index + 1}>{label}</option>)}
              </select>
            </label>
            <button type="button" className="button primary" disabled={!address || !outcome || busy} onClick={() => transact('report')}>Submit final result</button>
          </section>}
          <section className="card">
            <h2>Your withdrawal</h2>
            {withdrawal ? <>
              <p>{withdrawal.withdrawn ? 'Already withdrawn.' : `Available: ${formatEther(withdrawal.availableAmount)} ETH`}</p>
              {status === 'Pending' && <p className="hint">Funds are locked until the result is reported.</p>}
              <button type="button" className="button primary" disabled={busy || withdrawal.withdrawn || withdrawal.availableAmount === 0n} onClick={() => transact('withdraw')}>
                {status === 'Cancelled' && agreement.contractCreator.toLowerCase() === address.toLowerCase() ? 'Withdraw refund' : 'Withdraw payout'}
              </button>
            </> : <p className="hint">Connect your wallet to check your withdrawal.</p>}
          </section>
        </div>
      </div>}
    </>
  );
}

export function AgreementLookup({ wallet }) {
  const [input, setInput] = useState('');
  const [search, setSearch] = useState(null);
  const [error, setError] = useState('');
  function lookup(event) {
    event.preventDefault();
    const digits = input.trim();
    if (!/^[0-9]{1,78}$/.test(digits) || BigInt(digits) < 1n || BigInt(digits) > MaxUint256) {
      setSearch(null);
      setError('Enter a positive whole-number agreement ID.');
      return;
    }
    setError('');
    setSearch((previous) => ({ id: BigInt(digits).toString(), version: (previous?.version ?? 0) + 1 }));
  }
  const network = wallet.network;
  return (
    <div className="lookup">
      <div className="page-heading"><h1>Find agreement</h1></div>
      <form className="card lookup-form" onSubmit={lookup}>
        <label>Agreement ID<input required inputMode="numeric" value={input} onChange={(event) => setInput(event.target.value)} /></label>
        <button type="submit" className="button outline" disabled={!network?.contractAddress}>Look up</button>
        {!network && <p className="hint">Use MetaMask on Anvil or Sepolia to look up an agreement.</p>}
        {network && !network.contractAddress && <p className="hint">Set <code>{network.configKey}</code> to the deployed contract address.</p>}
      </form>
      {error && <p role="alert" className="notice error">{error}</p>}
      {search && network && <AgreementDetails key={`${search.version}-${wallet.address ?? ''}`} wallet={wallet} id={search.id} />}
    </div>
  );
}
