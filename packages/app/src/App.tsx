import { useAccount, useConnect, useDisconnect } from 'wagmi'
import { injected } from 'wagmi/connectors'

function ConnectControls() {
  const { address, isConnected } = useAccount()
  const { connect } = useConnect()
  const { disconnect } = useDisconnect()

  if (!isConnected) {
    return (
      <button onClick={() => connect({ connector: injected() })}>
        Connect wallet
      </button>
    )
  }

  const displayAddress = `${address?.slice(0, 6)}…${address?.slice(-4)}`

  return (
    <div style={{ display: 'flex', gap: '1rem', alignItems: 'center' }}>
      <span>{displayAddress}</span>
      <button onClick={() => disconnect()}>Disconnect</button>
    </div>
  )
}

export default function App() {
  return (
    <>
      <header>
        <h1>Bridgerton</h1>
        <p>cross-chain messaging demo</p>
      </header>

      <main style={{ display: 'flex', flexDirection: 'column', gap: '1rem' }}>
        <ConnectControls />

        {/* <SendForm /> mounts here (next task) */}
      </main>
    </>
  )
}
