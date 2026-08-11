module.exports = {
  rootDir: '..',
  testEnvironment: 'node',
  transform: { '^.+\\.ts$': ['ts-jest', { tsconfig: 'tsconfig.json', isolatedModules: true }] },
  testMatch: ['**/test/**/*.spec.ts', '**/test/**/*.e2e-spec.ts'],
  collectCoverageFrom: ['src/**/*.ts', '!src/**/*.module.ts', '!src/main.ts'],
  coverageThreshold: {
    global: { statements: 60, branches: 45, functions: 55, lines: 60 },
    'src/modules/quotes/**': { statements: 85, branches: 75, functions: 85, lines: 85 },
    'src/common/money/**': { statements: 95, branches: 90, functions: 95, lines: 95 },
  },
  moduleFileExtensions: ['ts', 'js', 'json'],
};
