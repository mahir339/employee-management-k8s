import type { Employee, EmployeePayload } from '../types/employee';

// Relative by default: in Kubernetes the Ingress routes /api on the same host
// to the backend Service, so no CORS and no hardcoded host. Override with
// VITE_API_BASE at build time for local dev (e.g. http://127.0.0.1:8000/api/employees).
const API_BASE = import.meta.env.VITE_API_BASE ?? '/api/employees';

export async function fetchEmployees(): Promise<Employee[]> {
  const res = await fetch(API_BASE);
  if (!res.ok) throw new Error('Failed to load employees');
  return res.json();
}

export async function createEmployee(payload: EmployeePayload): Promise<Employee> {
  const res = await fetch(API_BASE, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
  if (!res.ok) throw new Error('Failed to create employee');
  return res.json();
}

export async function updateEmployee(id: number, payload: EmployeePayload): Promise<Employee> {
  const res = await fetch(`${API_BASE}/${id}`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
  if (!res.ok) throw new Error('Failed to update employee');
  return res.json();
}

export async function deleteEmployee(id: number): Promise<void> {
  const res = await fetch(`${API_BASE}/${id}`, { method: 'DELETE' });
  if (!res.ok) throw new Error('Failed to delete employee');
}
