export type Asset = { name: string; symbol: string; own: boolean };
export type Sector = { sector: string; industries: string[] };

export const assets: Asset[] = [
  { name: "Borr Drilling Limited", symbol: "BORR", own: false },
  { name: "United Rentals", symbol: "URI", own: true },
  { name: "International Paper Company", symbol: "IP", own: true },
];

export const sectors: Sector[] = [
  {
    sector: "Healthcare",
    industries: [
      "Health Information Services",
      "Drug Manufacturers (General)",
      "Biotechnology",
      "Drug Manufacturers - Specialty & Generic",
    ],
  },
  {
    sector: "Financials",
    industries: ["Credit Services", "Insurance – Reinsurance"],
  },
  {
    sector: "Technology",
    industries: [
      "Computer Hardware",
      "Communication Equipment",
      "Semiconductors",
      "Software - Infrastructure",
      "Solar",
    ],
  },
  {
    sector: "Industrials",
    industries: [
      "Aerospace & Defense",
      "Rental & Leasing Services",
      "Staffing & Employment Services",
    ],
  },
];
