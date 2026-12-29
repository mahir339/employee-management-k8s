// G-5 CI: the API client sends the right method, URL and body, and turns HTTP
// errors into exceptions. fetch is replaced by a mock, so no backend is needed.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { createEmployee, deleteEmployee, fetchEmployees, updateEmployee } from './employees';
import type { EmployeePayload } from '../types/employee';

const payload: EmployeePayload = {
  full_name: 'Dana Kim',
  email: 'dana@example.com',
  role: 'Designer',
  department: 'Design',
  status: 'Active',
  location: 'Remote',
  joined_date: '2026-04-01',
};

function mockFetch(status: number, body: unknown = null) {
  const fn = vi.fn(async () => new Response(body === null ? null : JSON.stringify(body), { status }));
  vi.stubGlobal('fetch', fn);
  return fn;
}

afterEach(() => vi.unstubAllGlobals());

describe('employees API client', () => {
  it('loads the list from the relative /api/employees path', async () => {
    const fn = mockFetch(200, [{ id: 1, ...payload }]);
    const list = await fetchEmployees();
    expect(fn).toHaveBeenCalledWith('/api/employees');
    expect(list).toHaveLength(1);
    expect(list[0].full_name).toBe('Dana Kim');
  });

  it('throws when the list request fails', async () => {
    mockFetch(503);
    await expect(fetchEmployees()).rejects.toThrow('Failed to load employees');
  });

  it('creates with POST and a JSON body', async () => {
    const fn = mockFetch(201, { id: 7, ...payload });
    const created = await createEmployee(payload);
    expect(created.id).toBe(7);
    expect(fn).toHaveBeenCalledWith('/api/employees', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
  });

  it('updates with PUT on /api/employees/<id>', async () => {
    const fn = mockFetch(200, { id: 7, ...payload });
    await updateEmployee(7, payload);
    expect(fn).toHaveBeenCalledWith('/api/employees/7', expect.objectContaining({ method: 'PUT' }));
  });

  it('deletes with DELETE and throws on 404', async () => {
    const fn = mockFetch(204);
    await deleteEmployee(7);
    expect(fn).toHaveBeenCalledWith('/api/employees/7', { method: 'DELETE' });

    mockFetch(404);
    await expect(deleteEmployee(7)).rejects.toThrow('Failed to delete employee');
  });
});
