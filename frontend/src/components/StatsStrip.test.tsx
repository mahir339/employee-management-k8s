// G-5 CI: the stats cards count members, active share and departments correctly.
// Rendered to static HTML (react-dom/server), so no browser or DOM library is needed.
import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { StatsStrip } from './StatsStrip';
import type { Employee } from '../types/employee';

const base = { email: 'x@example.com', role: 'Engineer', location: 'Remote', joined_date: '2026-01-15' };

const employees: Employee[] = [
  { id: 1, full_name: 'A', department: 'Engineering', status: 'Active', ...base },
  { id: 2, full_name: 'B', department: 'Engineering', status: 'Active', ...base },
  { id: 3, full_name: 'C', department: 'Sales', status: 'On Leave', ...base },
];

describe('StatsStrip', () => {
  it('shows totals, active percentage and department count', () => {
    const html = renderToStaticMarkup(<StatsStrip employees={employees} />);
    expect(html).toContain('Total Team Members');
    expect(html).toMatch(/>3<\/p>/);                 // 3 members
    expect(html).toContain('67% of workforce');       // 2 of 3 active
    expect(html).toMatch(/>2<\/p>/);                 // 2 departments
  });

  it('does not divide by zero for an empty list', () => {
    const html = renderToStaticMarkup(<StatsStrip employees={[]} />);
    expect(html).toContain('0% of workforce');
  });
});
