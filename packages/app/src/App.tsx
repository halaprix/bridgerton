import { useState } from 'react'
import { useAccount, useConnect, useDisconnect } from 'wagmi'
import { injected } from 'wagmi/connectors'
import { SendForm, type SentMessageInfo } from './components/SendForm'
import { MessageStatus } from './components/MessageStatus'
import { RetryButton } from './components/RetryButton'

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
  const [lastSent, setLastSent] = useState<SentMessageInfo | null>(null)

  return (
    <>
      <header>
        <h1>Bridgerton</h1>
        <p>cross-chain messaging demo</p>
      </header>

      <main style={{ display: 'flex', flexDirection: 'column', gap: '1rem' }}>
        <ConnectControls />

        <SendForm onSent={setLastSent} />

        {lastSent && (
          <section>
            <h2>Last message</h2>
            <p>{`${lastSent.messageId.slice(0, 6)}…${lastSent.messageId.slice(-4)}`}</p>
            <MessageStatus
              messageId={lastSent.messageId}
              srcChainId={lastSent.srcChainId}
              dstChainId={lastSent.dstChainId}
              threshold={lastSent.threshold}
            />
            <RetryButton sent={lastSent} />
          </section>
        )}
      </main>
    </>
  )
}
