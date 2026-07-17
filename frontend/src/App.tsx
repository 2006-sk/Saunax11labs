import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom'
import IntakePage from './pages/IntakePage'
import DashboardPage from './pages/DashboardPage'
export default function App(){return <BrowserRouter><Routes><Route path="/" element={<IntakePage/>}/><Route path="/case/:caseId" element={<DashboardPage/>}/><Route path="*" element={<Navigate to="/" replace/>}/></Routes></BrowserRouter>}
