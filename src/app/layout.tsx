import type { Metadata } from "next";import "./globals.css";
export const metadata:Metadata={title:"Human Bingo — Meet. Match. Blackout.",description:"A live multiplayer Human Bingo experience for events."};
export default function RootLayout({children}:{children:React.ReactNode}){return <html lang="en"><body>{children}</body></html>}