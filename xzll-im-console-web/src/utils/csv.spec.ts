import { describe, expect, it } from 'vitest'
import { toCsv } from './csv'

describe('toCsv', () => {
  it('neutralizes spreadsheet formulas in exported values', () => {
    const csv = toCsv([
      { value: '=1+1' },
      { value: '+SUM(A1:A2)' },
      { value: '-2+3' },
      { value: '@cmd' }
    ])

    expect(csv).toBe("value\n'=1+1\n'+SUM(A1:A2)\n'-2+3\n'@cmd")
  })
})
