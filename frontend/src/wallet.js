import { BrowserProvider, Contract, toQuantity } from 'ethers';
import { useCallback, useEffect, useRef, useState } from 'react';
import { ethereumAddress } from './agreement.js';

export const NETWORKS = {
  31337: {
    id: 31337,
    name: 'Anvil',
    configKey: 'VITE_FIGHTPAY_ANVIL_ADDRESS',
    contractAddress: import.meta.env.VITE_FIGHTPAY_ANVIL_ADDRESS,
  },
  11155111: {
    id: 11155111,
    name: 'Sepolia',
    configKey: 'VITE_FIGHTPAY_SEPOLIA_ADDRESS',
    contractAddress: import.meta.env.VITE_FIGHTPAY_SEPOLIA_ADDRESS,
    explorer: 'https://sepolia.etherscan.io/tx/',
  },
};

const payoutRule = '(uint256 fixedAmount, uint8 percentage)';
const recipient = `(string name, address walletAddress, ${payoutRule} winPayout, ${payoutRule} lossPayout, ${payoutRule} drawPayout)`;
const abi = [
  'event AgreementCreated(uint256 indexed agreementId)',
  `function createAndFund(string boxerAname, string boxerBname, uint256 purseAmount, ${recipient}[] recipients) payable returns (uint256 agreementId)`,
  `function getAgreement(uint256 agreementId) view returns ((string boxerAname, string boxerBname, address contractCreator, uint256 purseAmount, ${recipient}[] recipients, uint8 status))`,
  'function getWithdrawalInfo(uint256 agreementId, address wallet) view returns (uint256 availableAmount, bool withdrawn)',
  'function reportResult(uint256 agreementId, uint8 result)',
  'function withdraw(uint256 agreementId)',
];

function legacyMetaMask() {
  const injected = window.ethereum;
  return injected?.providers?.find((provider) => provider.isMetaMask)
    ?? (injected?.isMetaMask ? injected : null);
}

export function useWallet() {
  const [provider, setProvider] = useState(legacyMetaMask);
  const [state, setState] = useState({ provider: null, address: '', chainId: null });
  const updateId = useRef(0);

  const refresh = useCallback(async () => {
    if (!provider) return;
    const id = ++updateId.current;
    try {
      const [accounts, chainId] = await Promise.all([
        provider.request({ method: 'eth_accounts' }),
        provider.request({ method: 'eth_chainId' }),
      ]);
      if (id === updateId.current) {
        setState({ provider, address: accounts[0] ?? '', chainId: Number(chainId) });
      }
    } catch {
      if (id === updateId.current) setState({ provider, address: '', chainId: null });
    }
  }, [provider]);

  useEffect(() => {
    function detectWallet(event) {
      if (event.detail?.info?.rdns === 'io.metamask' && event.detail.provider?.request) {
        setProvider(event.detail.provider);
      }
    }
    window.addEventListener('eip6963:announceProvider', detectWallet);
    window.dispatchEvent(new Event('eip6963:requestProvider'));
    return () => window.removeEventListener('eip6963:announceProvider', detectWallet);
  }, []);

  useEffect(() => {
    if (!provider) return;
    function handleDisconnect() {
      updateId.current += 1;
      setState({ provider, address: '', chainId: null });
    }
    provider.on('accountsChanged', refresh);
    provider.on('chainChanged', refresh);
    provider.on('connect', refresh);
    provider.on('disconnect', handleDisconnect);
    refresh();
    return () => {
      updateId.current += 1;
      provider.removeListener('accountsChanged', refresh);
      provider.removeListener('chainChanged', refresh);
      provider.removeListener('connect', refresh);
      provider.removeListener('disconnect', handleDisconnect);
    };
  }, [provider, refresh]);

  async function connect() {
    if (!provider) throw new Error('Install MetaMask and reload this page.');
    const browserProvider = new BrowserProvider(provider);
    await browserProvider.send('eth_requestAccounts', []);
    await refresh();
  }

  async function switchNetwork(network) {
    const chainId = toQuantity(network.id);
    const switchRequest = { method: 'wallet_switchEthereumChain', params: [{ chainId }] };
    try {
      await provider.request(switchRequest);
    } catch (error) {
      const nestedCode = error.data?.originalError?.code;
      if (Number(nestedCode ?? error.code) !== 4902) throw error;
      if (network.id !== NETWORKS[31337].id) {
        throw new Error('Enable test networks in MetaMask, select Sepolia there, then try again.');
      }
      await provider.request({
        method: 'wallet_addEthereumChain',
        params: [{
          chainId,
          chainName: 'Anvil Local',
          rpcUrls: ['http://127.0.0.1:8545'],
          nativeCurrency: { name: 'Ether', symbol: 'ETH', decimals: 18 },
        }],
      });
      if (Number(await provider.request({ method: 'eth_chainId' })) !== network.id) {
        await provider.request(switchRequest);
      }
    }
    await refresh();
  }

  const { address, chainId } = state.provider === provider ? state : {};
  return { provider, address, chainId, network: NETWORKS[chainId], connect, switchNetwork };
}

export async function fightPayContract(wallet, writable = false) {
  const { address, network, provider } = wallet;
  if (!provider || !network || (writable && !address)) throw new Error('Connect MetaMask on Anvil or Sepolia.');

  let contractAddress;
  try {
    contractAddress = ethereumAddress(network.contractAddress?.trim() ?? '');
  } catch {
    throw new Error(`Set ${network.configKey} to the deployed FightPay address in .env.local.`);
  }

  const browserProvider = new BrowserProvider(provider);
  const connectedNetwork = await browserProvider.getNetwork();
  if (connectedNetwork.chainId !== BigInt(network.id)) {
    throw new Error('The active network changed. Check MetaMask and try again.');
  }
  if (await browserProvider.getCode(contractAddress) === '0x') {
    throw new Error(`No FightPay contract was found at the configured address on ${network.name}.`);
  }

  const runner = writable ? await browserProvider.getSigner(address) : browserProvider;
  return new Contract(contractAddress, abi, runner);
}

export async function createAndFund(wallet, agreement) {
  const contract = await fightPayContract(wallet, true);
  return contract.createAndFund(
    agreement.boxerAName,
    agreement.boxerBName,
    agreement.purseAmount,
    agreement.contractRecipients,
    { value: agreement.purseAmount, chainId: wallet.network.id },
  );
}

export function walletError(error, fallback) {
  const code = error.code ?? error.info?.error?.code;
  if (code === 'ACTION_REJECTED' || Number(code) === 4001) return 'Request declined in MetaMask.';
  if (Number(code) === -32002) return 'Open MetaMask to complete the pending request.';
  if (code === 'INSUFFICIENT_FUNDS') return 'The wallet needs enough test ETH for the purse and gas.';
  if (code === 'CALL_EXCEPTION') {
    return error.reason ? `The contract rejected the transaction: ${error.reason}` : 'The contract rejected the transaction.';
  }
  return error.code ? fallback : (error.message || fallback);
}
