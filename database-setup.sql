-- Comprehensive Database Setup for Budget Tracker
-- Run this SQL file in your Supabase SQL editor or PostgreSQL database

-- Enable necessary extensions
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";

-- Set JWT secret (replace with your actual secret)
-- ALTER DATABASE postgres SET "app.jwt_secret" TO 'your-jwt-secret-here';

-- Create teams table
CREATE TABLE IF NOT EXISTS teams (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  budget DECIMAL(10,2) DEFAULT NULL, -- NULL means unlimited budget
  color TEXT NOT NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Create members table
CREATE TABLE IF NOT EXISTS members (
  id TEXT PRIMARY KEY DEFAULT gen_random_uuid()::text,
  team_id TEXT NOT NULL REFERENCES teams(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  UNIQUE(team_id, name)
);

-- Create expenditures table
CREATE TABLE IF NOT EXISTS expenditures (
  id TEXT PRIMARY KEY DEFAULT gen_random_uuid()::text,
  team_id TEXT NOT NULL,
  member_id TEXT REFERENCES members(id) ON DELETE SET NULL,
  amount DECIMAL(10,2) NOT NULL,
  unit_price DECIMAL(10,2) NOT NULL,
  quantity INTEGER NOT NULL,
  description TEXT NOT NULL,
  date DATE NOT NULL,
  created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
  -- Store historical names in case team/member gets deleted
  team_name_historical TEXT,
  member_name_historical TEXT
);

-- Create indexes for better performance
CREATE INDEX IF NOT EXISTS idx_teams_name ON teams(name);
CREATE INDEX IF NOT EXISTS idx_members_team_id ON members(team_id);
CREATE INDEX IF NOT EXISTS idx_members_name ON members(name);
CREATE INDEX IF NOT EXISTS idx_expenditures_team_id ON expenditures(team_id);
CREATE INDEX IF NOT EXISTS idx_expenditures_member_id ON expenditures(member_id);
CREATE INDEX IF NOT EXISTS idx_expenditures_date ON expenditures(date);
CREATE INDEX IF NOT EXISTS idx_expenditures_created_at ON expenditures(created_at);

-- Enable Row Level Security
ALTER TABLE teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE members ENABLE ROW LEVEL SECURITY;
ALTER TABLE expenditures ENABLE ROW LEVEL SECURITY;

-- Create policies (allow all operations for now - customize based on your auth needs)
CREATE POLICY "Enable all access for teams" ON teams FOR ALL USING (true);
CREATE POLICY "Enable all access for members" ON members FOR ALL USING (true);
CREATE POLICY "Enable all access for expenditures" ON expenditures FOR ALL USING (true);

-- Insert default teams with Chinese names
INSERT INTO teams (id, name, budget, color) VALUES
  ('1', 'Chen Long', 9800, '#3b82f6'),
  ('2', '李行舟', 8400, '#10b981'),
  ('3', '天意', 8400, '#f59e0b'),
  ('4', '沉浮', 5600, '#ef4444')
ON CONFLICT (name) DO NOTHING;

-- Create function to get team summary with spending
CREATE OR REPLACE FUNCTION get_team_summary(selected_year INTEGER DEFAULT NULL, selected_month INTEGER DEFAULT NULL)
RETURNS TABLE (
  team_id TEXT,
  team_name TEXT,
  budget DECIMAL,
  member_count BIGINT,
  individual_budget DECIMAL,
  total_spent DECIMAL,
  remaining DECIMAL,
  percentage_used DECIMAL
) AS $$
DECLARE
  date_start DATE;
  date_end DATE;
BEGIN
  -- Calculate date range
  IF selected_year IS NOT NULL AND selected_month IS NOT NULL THEN
    date_start := make_date(selected_year, selected_month, 1);
    date_end := (date_start + INTERVAL '1 month - 1 day')::DATE;
  ELSE
    date_start := date_trunc('month', CURRENT_DATE)::DATE;
    date_end := (date_trunc('month', CURRENT_DATE) + INTERVAL '1 month - 1 day')::DATE;
  END IF;

  RETURN QUERY
  SELECT 
    t.id::TEXT as team_id,
    t.name as team_name,
    t.budget,
    COALESCE(team_counts.member_count, 0) as member_count,
    CASE 
      WHEN t.budget IS NOT NULL AND team_counts.member_count > 0 THEN 
        (t.budget / team_counts.member_count)
      ELSE NULL 
    END as individual_budget,
    COALESCE(team_spending.total_spent, 0) as total_spent,
    CASE 
      WHEN t.budget IS NOT NULL THEN 
        (t.budget - COALESCE(team_spending.total_spent, 0))
      ELSE NULL
    END as remaining,
    CASE 
      WHEN t.budget IS NOT NULL AND t.budget > 0 THEN 
        (COALESCE(team_spending.total_spent, 0) / t.budget * 100)
      ELSE NULL 
    END as percentage_used
  FROM teams t
  LEFT JOIN (
    SELECT team_id, COUNT(*) as member_count
    FROM members
    GROUP BY team_id
  ) team_counts ON t.id = team_counts.team_id
  LEFT JOIN (
    SELECT 
      team_id,
      SUM(amount) as total_spent
    FROM expenditures e
    WHERE e.date >= date_start AND e.date <= date_end
    GROUP BY team_id
  ) team_spending ON t.id = team_spending.team_id
  ORDER BY t.name;
END;
$$ LANGUAGE plpgsql;

-- Create function to get member summary with spending
CREATE OR REPLACE FUNCTION get_member_summary(selected_year INTEGER DEFAULT NULL, selected_month INTEGER DEFAULT NULL)
RETURNS TABLE (
  member_id TEXT,
  member_name TEXT,
  team_id TEXT,
  team_name TEXT,
  individual_budget DECIMAL,
  total_spent DECIMAL,
  remaining DECIMAL,
  percentage_used DECIMAL
) AS $$
DECLARE
  date_start DATE;
  date_end DATE;
BEGIN
  -- Calculate date range
  IF selected_year IS NOT NULL AND selected_month IS NOT NULL THEN
    date_start := make_date(selected_year, selected_month, 1);
    date_end := (date_start + INTERVAL '1 month - 1 day')::DATE;
  ELSE
    date_start := date_trunc('month', CURRENT_DATE)::DATE;
    date_end := (date_trunc('month', CURRENT_DATE) + INTERVAL '1 month - 1 day')::DATE;
  END IF;

  RETURN QUERY
  SELECT 
    m.id::TEXT as member_id,
    m.name as member_name,
    m.team_id::TEXT,
    t.name as team_name,
    CASE 
      WHEN t.budget IS NOT NULL AND team_member_count.member_count > 0 THEN 
        (t.budget / team_member_count.member_count)
      ELSE NULL 
    END as individual_budget,
    COALESCE(member_spending.total_spent, 0) as total_spent,
    CASE 
      WHEN t.budget IS NOT NULL AND team_member_count.member_count > 0 THEN 
        ((t.budget / team_member_count.member_count) - COALESCE(member_spending.total_spent, 0))
      ELSE NULL
    END as remaining,
    CASE 
      WHEN t.budget IS NOT NULL AND t.budget > 0 AND team_member_count.member_count > 0 THEN 
        (COALESCE(member_spending.total_spent, 0) / (t.budget / team_member_count.member_count) * 100)
      ELSE NULL 
    END as percentage_used
  FROM members m
  LEFT JOIN teams t ON m.team_id = t.id
  LEFT JOIN (
    SELECT team_id, COUNT(*) as member_count
    FROM members
    GROUP BY team_id
  ) team_member_count ON m.team_id = team_member_count.team_id
  LEFT JOIN (
    SELECT 
      member_id,
      SUM(amount) as total_spent
    FROM expenditures e
    WHERE e.date >= date_start AND e.date <= date_end AND member_id IS NOT NULL
    GROUP BY member_id
  ) member_spending ON m.id = member_spending.member_id
  ORDER BY t.name, m.name;
END;
$$ LANGUAGE plpgsql;

-- Create views for easy access
CREATE OR REPLACE VIEW current_month_team_summary AS
SELECT * FROM get_team_summary();

CREATE OR REPLACE VIEW current_month_member_summary AS 
SELECT * FROM get_member_summary();

-- Create trigger function to preserve historical names
CREATE OR REPLACE FUNCTION preserve_historical_names()
RETURNS TRIGGER AS $$
BEGIN
  -- Set historical team name if not already set
  IF NEW.team_name_historical IS NULL THEN
    SELECT name INTO NEW.team_name_historical 
    FROM teams 
    WHERE id = NEW.team_id;
  END IF;
  
  -- Set historical member name if member_id is provided and not already set
  IF NEW.member_id IS NOT NULL AND NEW.member_name_historical IS NULL THEN
    SELECT name INTO NEW.member_name_historical 
    FROM members 
    WHERE id = NEW.member_id;
  END IF;
  
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Create trigger to automatically preserve historical names
DROP TRIGGER IF EXISTS preserve_names_trigger ON expenditures;
CREATE TRIGGER preserve_names_trigger
  BEFORE INSERT OR UPDATE ON expenditures
  FOR EACH ROW
  EXECUTE FUNCTION preserve_historical_names();

-- Grant necessary permissions (adjust based on your needs)
-- GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated;
-- GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;
-- GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO anon, authenticated;

-- Optional: Create some sample members for testing
-- INSERT INTO members (team_id, name) VALUES
--   ('1', 'Chen Long Member 1'),
--   ('1', 'Chen Long Member 2'),
--   ('2', '李行舟 Member 1'),
--   ('2', '李行舟 Member 2'),
--   ('3', '天意 Member 1'),
--   ('4', '沉浮 Member 1')
-- ON CONFLICT (team_id, name) DO NOTHING;

-- Success message
DO $$
BEGIN
  RAISE NOTICE 'Database setup completed successfully!';
  RAISE NOTICE 'Tables created: teams, members, expenditures';
  RAISE NOTICE 'Functions created: get_team_summary(), get_member_summary()';
  RAISE NOTICE 'Views created: current_month_team_summary, current_month_member_summary';
  RAISE NOTICE 'Default teams inserted with Chinese names';
END $$;