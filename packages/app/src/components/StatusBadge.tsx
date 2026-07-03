interface StatusBadgeProps {
  status: 'Pending' | 'Delivered' | 'Acknowledged' | 'Unknown'
}

export function StatusBadge({ status }: StatusBadgeProps) {
  const dotClass = {
    'Pending': 'dot-pending',
    'Delivered': 'dot-delivered',
    'Acknowledged': 'dot-acknowledged',
    'Unknown': 'dot-pending',
  }[status]

  return (
    <span>
      <span className={dotClass} />
      {status}
    </span>
  )
}
