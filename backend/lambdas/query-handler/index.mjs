import { DynamoDBClient } from '@aws-sdk/client-dynamodb';
import {
  DynamoDBDocumentClient,
  PutCommand,
  QueryCommand,
  ScanCommand,
  UpdateCommand
} from '@aws-sdk/lib-dynamodb';

const ddb = DynamoDBDocumentClient.from(new DynamoDBClient({}));

const REQUESTS_TABLE = process.env.REQUESTS_TABLE;
const BALANCES_TABLE = process.env.BALANCES_TABLE;
const CONFIG_TABLE = process.env.CONFIG_TABLE;

const DEFAULT_CONFIG = [
  {
    leave_type: 'sick',
    display_name: 'Sick Leave',
    annual_quota: 12,
    carry_forward_allowed: false,
    max_carry_forward: 0,
    requires_hr_over_days: 5,
    color: '#ef4444',
    description: 'Medical recovery, doctor appointments, and health emergencies.'
  },
  {
    leave_type: 'casual',
    display_name: 'Casual Leave',
    annual_quota: 10,
    carry_forward_allowed: false,
    max_carry_forward: 0,
    requires_hr_over_days: 5,
    color: '#f59e0b',
    description: 'Short-notice personal matters and errands.'
  },
  {
    leave_type: 'earned',
    display_name: 'Earned / Annual Leave',
    annual_quota: 18,
    carry_forward_allowed: true,
    max_carry_forward: 8,
    requires_hr_over_days: 5,
    color: '#3b82f6',
    description: 'Planned vacations and extended personal time off.'
  },
  {
    leave_type: 'unpaid',
    display_name: 'Unpaid Leave (LOP)',
    annual_quota: 30,
    carry_forward_allowed: false,
    max_carry_forward: 0,
    requires_hr_over_days: 5,
    color: '#8b5cf6',
    description: 'Loss-of-pay leave when paid quotas are exhausted.'
  }
];

function response(statusCode, body) {
  return {
    statusCode,
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body)
  };
}

async function ensureConfigSeeded() {
  const scan = await ddb.send(new ScanCommand({ TableName: CONFIG_TABLE }));
  if ((scan.Items || []).length > 0) return scan.Items;
  for (const item of DEFAULT_CONFIG) {
    await ddb.send(new PutCommand({ TableName: CONFIG_TABLE, Item: item }));
  }
  return DEFAULT_CONFIG;
}

export const handler = async (event) => {
  try {
    const method = event.requestContext?.http?.method || event.httpMethod || 'GET';
    const path = event.rawPath || event.path || '';
    const qs = event.queryStringParameters || {};
    const claims = event.requestContext?.authorizer?.jwt?.claims || {};
    const currentEmployeeId = qs.employee_id || claims['custom:employee_id'] || claims.sub;
    const currentEmployeeEmail = claims.email || '';

    // GET /config
    if (method === 'GET' && path.endsWith('/config')) {
      const items = await ensureConfigSeeded();
      return response(200, items);
    }

    // PUT /config/{leave_type}
    if (method === 'PUT' && path.includes('/config/')) {
      const leaveType = event.pathParameters?.leave_type || path.split('/').pop();
      const body = typeof event.body === 'string' ? JSON.parse(event.body) : event.body || {};
      const updated = await ddb.send(
        new UpdateCommand({
          TableName: CONFIG_TABLE,
          Key: { leave_type: leaveType },
          UpdateExpression: 'SET annual_quota = :q',
          ExpressionAttributeValues: { ':q': Number(body.annual_quota) },
          ReturnValues: 'ALL_NEW'
        })
      );
      return response(200, updated.Attributes);
    }

    // GET /balances
    if (method === 'GET' && path.endsWith('/balances')) {
      const cfgItems = await ensureConfigSeeded();
      const year = new Date().getUTCFullYear();
      const balRes = await ddb.send(
        new QueryCommand({
          TableName: BALANCES_TABLE,
          KeyConditionExpression: 'employee_id = :eid',
          ExpressionAttributeValues: { ':eid': currentEmployeeId }
        })
      );

      let balances = balRes.Items || [];
      if (balances.length === 0) {
        balances = [];
        for (const cfg of cfgItems) {
          const item = {
            employee_id: currentEmployeeId,
            employee_email: currentEmployeeEmail,
            balance_key: `${cfg.leave_type}#${year}`,
            leave_type: cfg.leave_type,
            year,
            allocated: cfg.annual_quota,
            carry_forward: 0,
            used: 0,
            remaining: cfg.annual_quota
          };
          await ddb.send(new PutCommand({ TableName: BALANCES_TABLE, Item: item }));
          balances.push(item);
        }
      } else if (currentEmployeeEmail) {
        for (const bal of balances) {
          if (!bal.employee_email) {
            bal.employee_email = currentEmployeeEmail;
            await ddb.send(
              new UpdateCommand({
                TableName: BALANCES_TABLE,
                Key: { employee_id: bal.employee_id, balance_key: bal.balance_key },
                UpdateExpression: 'SET employee_email = :em',
                ExpressionAttributeValues: { ':em': currentEmployeeEmail }
              })
            );
          }
        }
      }

      const reqRes = await ddb.send(
        new QueryCommand({
          TableName: REQUESTS_TABLE,
          KeyConditionExpression: 'employee_id = :eid',
          ExpressionAttributeValues: { ':eid': currentEmployeeId }
        })
      );
      const pending = (reqRes.Items || []).filter(
        (r) => r.status === 'PENDING_MANAGER' || r.status === 'PENDING_HR'
      );

      const enriched = balances.map((b) => {
        const cfg = cfgItems.find((c) => c.leave_type === b.leave_type) || {};
        const pendingDays = pending
          .filter((r) => r.leave_type === b.leave_type)
          .reduce((sum, r) => sum + (r.days || 0), 0);
        return {
          ...b,
          display_name: cfg.display_name || b.leave_type,
          color: cfg.color || '#3b82f6',
          carry_forward_allowed: Boolean(cfg.carry_forward_allowed),
          pending_days: pendingDays
        };
      });

      return response(200, enriched);
    }

    // GET /leaves/all (Manager & HR Console)
    if (method === 'GET' && path.endsWith('/leaves/all')) {
      const scan = await ddb.send(new ScanCommand({ TableName: REQUESTS_TABLE }));
      const items = (scan.Items || []).sort((a, b) => new Date(b.created_at) - new Date(a.created_at));
      return response(200, items);
    }

    // GET /leaves (Employee history)
    if (method === 'GET' && path.endsWith('/leaves')) {
      const q = await ddb.send(
        new QueryCommand({
          TableName: REQUESTS_TABLE,
          KeyConditionExpression: 'employee_id = :eid',
          ExpressionAttributeValues: { ':eid': currentEmployeeId }
        })
      );
      const items = (q.Items || []).sort((a, b) => new Date(b.created_at) - new Date(a.created_at));
      return response(200, items);
    }

    return response(404, { message: `Route ${method} ${path} not handled.` });
  } catch (err) {
    console.error('query-handler error:', err);
    return response(500, { message: err.message || 'Internal Server Error' });
  }
};
